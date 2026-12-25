# shellcheck shell=bash
# fleetctl 與所有 hook 共用的函式。
# 相容 macOS 內建的 bash 3.2：變數後面緊接中文字時一定要寫成 ${var}，
# 重要的判斷不用 <<< ，因為舊版會寫暫存檔，磁碟滿時會讀到空內容。

CHECKS="unit security e2e"   # verify 要全部通過的檢查，新增檢查時只改這裡與 run_check

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi | cut -d' ' -f1; }
now() { date '+%Y-%m-%dT%H:%M:%S%z'; }
# 從 stdin 找出完全相同的一行。讀完全部輸入，避免 grep -q 提早結束造成前面的程式失敗
has_line() { [ "$(grep -cxF -- "$1" || true)" != 0 ]; }

# git diff 不受個人設定影響
gdiff() {
  git -C "$ROOT" -c core.quotepath=off -c diff.noprefix=false -c diff.mnemonicPrefix=false -c diff.relative=false \
    diff --no-ext-diff --no-color --src-prefix=a/ --dst-prefix=b/ "$@"
}

# 找主分支：以遠端的預設分支為準，不看目前分支裡的設定
find_main_ref() {
  local r c
  r=$(git -C "$ROOT" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || r=
  if [ -z "$r" ]; then
    c=$(jq -r '.main_branch // empty' "$MAIN/.fleet/config.json" 2>/dev/null) || c=
    for c in "$c" main master; do
      [ -n "$c" ] || continue
      for r in "origin/$c" "$c"; do
        git -C "$ROOT" rev-parse -q --verify "$r^{commit}" >/dev/null 2>&1 && { echo "$r"; return 0; }
      done
    done
    return 1
  fi
  echo "$r"
}

read_main_cfg() { CFG=; [ -z "$MAIN_REF" ] || CFG=$(git -C "$ROOT" show "$MAIN_REF:.fleet/config.json" 2>/dev/null) || CFG=; }
valid_cfg() { printf '%s' "$CFG" | jq -e 'type == "object"' >/dev/null 2>&1; }
# 受保護、可以當成 MR 目標的分支：主分支，以及設定裡 base_branches 列出的樣式（例如 release/*）
is_main_name() {
  local p
  case $1 in "$MAIN_NAME"|"${ROOT_REF#origin/}"|main|master) return 0 ;; esac
  while IFS= read -r p; do
    # shellcheck disable=SC2254 # 樣式要展開
    [ -z "$p" ] || case $1 in $p) return 0 ;; esac
  done < <(printf '%s\n' "$BASES")
  return 1
}
# 切換成某個需求的基準分支，設定與規則也改讀那個分支。沒有指定需求時回到主分支
use_base() { # [需求目錄]
  local b=''
  MAIN_REF=$ROOT_REF; CFG=$ROOT_CFG
  [ -z "${1:-}" ] || b=$(state_get "$1" .base 2>/dev/null) || b=
  if [ -n "$b" ] && [ "$b" != "${ROOT_REF#origin/}" ]; then
    if git -C "$ROOT" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null; then MAIN_REF=origin/$b
    elif git -C "$ROOT" rev-parse -q --verify "refs/heads/$b" >/dev/null; then MAIN_REF=$b
    else MAIN_NAME=$b; apply_cfg; return 3; fi
    read_main_cfg; [ -n "$CFG" ] || CFG=$ROOT_CFG
  fi
  MAIN_NAME=${MAIN_REF#origin/}
  valid_cfg || { CFG='{}'; apply_cfg; return 2; }
  apply_cfg
}
apply_cfg() {
  # 只有明確寫 false 才關閉，寫錯時維持開啟
  E2E=1; CHECKS="unit security e2e"
  if [ "$(cfg '.e2e == false')" = true ]; then E2E=; CHECKS="unit security"; fi
  BASES=$(printf '%s\n%s\n' "$ROOT_CFG" "$CFG" | jq -r '(.base_branches // [])[]' 2>/dev/null | sort -u) || BASES=
}
# commit 是否已經在某一個受保護的分支裡，也就是已經合併
in_base() {
  local n
  [ -n "$MAIN_REF" ] && git -C "$ROOT" merge-base --is-ancestor "$1" "$MAIN_REF" && return 0
  while IFS= read -r n; do
    [ -z "$n" ] || [ "$n" = HEAD ] || ! is_main_name "$n" || return 0
  done < <(git -C "$ROOT" for-each-ref --contains "$1" --format='%(refname:lstrip=3)' refs/remotes/origin)
  return 1
}

# 設定 ROOT / MAIN / ART / CFG。
# 回傳 1：專案沒有啟用 fleet。
# 回傳 2：設定不是有效的 JSON。3：找不到 main_branch 指定的分支。這時變數用預設值，
# hook 仍照預設值防護，讓人可以修設定；fleetctl 與 push 一律停止，所以流程不會繼續往前。
# 設定以主分支為準，分支裡的修改要合併後才生效，避免為了通過檢查而改設定。
fleet_load() {
  ROOT=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 1
  [ -n "$ROOT" ] || return 1
  ROOT=$(cd "$ROOT" && pwd -P)
  COMMON=$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd -P) || return 1
  case $COMMON in */.git) MAIN=${COMMON%/.git} ;; *) MAIN=$ROOT ;; esac
  local want keep rc=0 d
  MAIN_REF=$(find_main_ref) || MAIN_REF=
  read_main_cfg
  if [ -z "$CFG" ] && want=$(git -C "$ROOT" config --get fleet.base); then
    # 預設分支上沒有設定，但開過以 release 分支為基準的需求
    CFG=$(git -C "$ROOT" show "origin/$want:.fleet/config.json" 2>/dev/null) || CFG=
  fi
  if [ -z "$CFG" ]; then
    # 還沒合併進主分支，也就是正在初始化
    if [ -f "$ROOT/.fleet/config.json" ]; then CFG=$(cat "$ROOT/.fleet/config.json")
    elif [ -f "$MAIN/.fleet/config.json" ]; then CFG=$(cat "$MAIN/.fleet/config.json")
    else return 1; fi
  fi
  valid_cfg || { CFG='{}'; rc=2; }
  # 開發用的主分支不一定是 GitLab 的預設分支，以設定的 main_branch 為準
  want=$(cfg '.main_branch // empty')
  if [ -n "$want" ] && [ "$want" != "${MAIN_REF#origin/}" ]; then
    keep=$CFG
    if git -C "$ROOT" rev-parse -q --verify "refs/remotes/origin/$want" >/dev/null; then MAIN_REF=origin/$want; read_main_cfg
    elif git -C "$ROOT" rev-parse -q --verify "refs/heads/$want" >/dev/null; then MAIN_REF=$want; read_main_cfg
    else rc=3; fi
    [ -n "$CFG" ] || CFG=$keep
    valid_cfg || { CFG='{}'; rc=2; }
  fi
  ART_REL=$(cfg '.artifacts_dir // "tmp/fleet"'); ART_REL=${ART_REL%/}
  ART=$ROOT/$ART_REL; MAIN_ART=$MAIN/$ART_REL
  ROOT_REF=$MAIN_REF; ROOT_CFG=$CFG
  d=$(feature_dir) || d=
  if [ $rc != 0 ]; then use_base || true
  elif use_base "$d"; then :
  else
    rc=$?
    # 已結束的需求，基準分支被刪除是正常的
    if [ "$(state_get "$d" .phase)" = done ]; then use_base || true; rc=0; fi
  fi
  return $rc
}
cfg() { printf '%s' "$CFG" | jq -r "$1"; }
in_worktree() { [ "$ROOT" != "$MAIN" ]; }
has_remote() { git -C "$ROOT" remote get-url origin >/dev/null 2>&1; }

# 把目前的需求文件同步到主工作目錄，worktree 被移除也不會遺失。只新增與覆蓋，不刪除。
# 使用者若直接改了主工作目錄的那份，先留一份備份再覆蓋。
mirror() {
  local d dest f b; in_worktree || return 0
  d=$(feature_dir) || return 0
  dest=$MAIN_ART/$(basename "$d")
  mkdir -p "$dest" || return 0
  for f in "$d"/*.md; do
    b=$dest/$(basename "$f")
    if [ -f "$f" ] && [ -f "$b" ] && [ -f "$dest/.synced" ] && [ "$b" -nt "$dest/.synced" ] && ! cmp -s "$f" "$b"; then
      cp "$b" "${b%.md}.主目錄修改-$(date +%H%M%S).md"
      echo "注意：$b 在主工作目錄被改過，已另存備份。請把需要的內容搬進這個 worktree 的檔案" >&2
    fi
  done
  cp -R "$d/." "$dest/" && touch "$dest/.synced"
}
# 需求正在另一個還存在的工作目錄進行時，印出那個目錄
owner_elsewhere() {
  local w; w=$(jq -r '.worktree // empty' "$1/state.json")
  [ -n "$w" ] && [ "$w" != "$ROOT" ] && [ -f "$w/$ART_REL/$(basename "$1")/state.json" ] && printf '%s\n' "$w"
}

# 目前的需求目錄；沒有就回傳 1
feature_dir() {
  local id
  id=$(cat "$ART/.current" 2>/dev/null) || return 1
  [ -n "$id" ] && [ -f "$ART/$id/state.json" ] || return 1
  printf '%s\n' "$ART/$id"
}
# 所有需求的目錄，優先用還在進行的 worktree 裡那一份
all_features() {
  local d w id
  for d in "$MAIN_ART"/*/state.json "$ART"/*/state.json; do
    [ -f "$d" ] || continue
    d=$(dirname "$d"); id=$(basename "$d")
    w=$(jq -r '.worktree // empty' "$d/state.json" 2>/dev/null)
    if [ -n "$w" ] && [ -f "$w/$ART_REL/$id/state.json" ]; then echo "$w/$ART_REL/$id"; else echo "$d"; fi
  done | sort -u
}
state_get() { jq -r "$2 // empty" "$1/state.json"; }
write_json() { # 檔案；內容從 stdin。先寫暫存檔，失敗時不會留下半份
  local t; t=$(mktemp "$(dirname "$1")/.tmp.XXXXXX") || return 1
  if cat >"$t" && jq -e . "$t" >/dev/null 2>&1; then mv "$t" "$1"; else rm -f "$t"; return 1; fi
}
state_set() { # dir filter [jq args]
  local d=$1 f=$2; shift 2
  jq "$@" "$f" "$d/state.json" | write_json "$d/state.json"
}

head_sha() { git -C "$ROOT" rev-parse HEAD 2>/dev/null; }
is_clean() { local s; s=$(git -C "$ROOT" status --porcelain --untracked-files=normal) && [ -z "$s" ]; }
base_sha() { git -C "$ROOT" merge-base "$MAIN_REF" "${1:-HEAD}"; }

evidence_at() { # dir kind sha：檢查結果是否綁定這個 commit 且通過
  [ -f "$1/evidence/$2.json" ] && [ -n "$3" ] || return 1
  [ "$(jq -r '.sha + " " + .result' "$1/evidence/$2.json" 2>/dev/null)" = "$3 PASS" ]
}
evidence_ok() { evidence_at "$1" "$2" "$(head_sha)"; }
verified_at() { evidence_at "$1" "$2" "$3" && [ "$(jq -r .clean "$1/evidence/$2.json")" = true ]; }
all_verified() { local k; for k in $CHECKS; do verified_at "$1" "$k" "$(head_sha)" || return 1; done; }
spec_approved() {
  local want; want=$(state_get "$1" .spec_sha)
  [ -n "$want" ] && [ -f "$1/spec.md" ] && [ "$(sha256 "$1/spec.md")" = "$want" ]
}
is_bug() { [ "$(state_get "$1" .type)" = bug ]; }
over_limit() { [ "$(jq -r '.bounces // 0' "$1/state.json")" -ge "$(cfg '.max_bounces // 3')" ]; }

# 移除 <!-- --> 註解，保留同一行其他文字。沒有結尾的註解原樣留下，不會吃掉後面的內容
no_comments() {
  [ ! -f "$1" ] || awk '
    { all = all $0 "\n" }
    END {
      while ((i = index(all, "<!--")) > 0) {
        rest = substr(all, i + 4); j = index(rest, "-->")
        if (j == 0) break
        printf "%s", substr(all, 1, i - 1); all = substr(rest, j + 3)
      }
      printf "%s", all
    }' "$1"
}
# questions.md 只能有：標題、空行、引用、縮排的補充說明，以及固定格式的問題。看不懂的行一律列出。
bad_questions() {
  no_comments "$1/questions.md" |
    grep -vE '^[[:space:]]*$|^#|^>|^([[:space:]]{2,}|	)' |
    grep -vE '^- \[[ x]\] Q[0-9]+ \[(擋開工|可假設)\]\[(業務|技術)\] .' || true
}
open_questions() { # dir 擋開工|可假設
  no_comments "$1/questions.md" | grep -E "^- \[ \] Q[0-9]+ \[$2\]" || true
}
# 每個「## 」段落都要有「- 狀態：已處理」，否則就算未處理
pending_interventions() {
  no_comments "$1/interventions.md" | awk '
    /^## / { if (open) n++; open = 1; any = 1; next }
    /^- 狀態(：|:) *已處理 *$/ { open = 0; next }
    !any && /[^ \t]/ && !/^#/ { stray = 1 }
    END { print n + open + stray }'
}

# ---- 使用者同意 ----
# hook 在跳出確認視窗時留下一次性憑證，指令執行時核對並用掉。繞過確認視窗就沒有憑證。
grant_file() { echo "$COMMON/fleet/grant-$(printf '%s' "$ROOT" | sha256)"; }
grant_clear() { rm -f "$(grant_file)"; }
grant_add() { mkdir -p "$COMMON/fleet" && printf '%s\n' "$1" >"$(grant_file)"; }
grant_use() { # 動作名稱與參數，要和確認視窗顯示的完全相同
  local f; f=$(grant_file)
  if [ -f "$f" ] && [ "$(cat "$f")" = "$1" ]; then rm -f "$f"; return 0; fi
  # 使用者自己在終端機執行
  [ -z "${CLAUDECODE:-}" ] && [ -t 0 ] && [ -t 1 ]
}

# ---- 角色能改的檔案 ----
role_may() { # role 相對路徑；不行時印出原因並回傳 1
  case $2 in "$ART_REL"/*/state.json|"$ART_REL"/*/evidence/*|"$ART_REL"/.current|.fleet/compat-allow.txt|.fleet/security-allow.txt)
    echo "流程狀態與例外只能用 fleetctl 更新"; return 1 ;; esac
  case $1 in
    lead) case $2 in
        "$ART_REL"/*) return 0 ;;
        .fleet/rules/*|.fleet/decisions/*|.fleet/retro/*|.fleet/glossary.md|CLAUDE.md|*/CLAUDE.md)
          case $(git -C "$ROOT" branch --show-current) in fleet-retro/*) return 0 ;; esac
          echo "規則要由使用者核准才生效，只能在 fleet-retro/ 分支修改"; return 1 ;;
      esac; echo "產品程式碼請交給 rd"; return 1 ;;
    planner) case $2 in "$ART_REL"/*/plan.md) return 0 ;; esac; echo "只能寫 plan.md"; return 1 ;;
    reviewer) case $2 in "$ART_REL"/*/review.md) return 0 ;; esac; echo "只能寫 review.md，問題請退回給 rd"; return 1 ;;
    qa) case $2 in
        *_test.go|testdata/*|*/testdata/*|test/*|compose.e2e.yml|scripts/e2e.sh|"$ART_REL"/*/qa-report.md) return 0 ;;
      esac; echo "只能改測試與 qa-report.md，產品問題請回報 FAIL"; return 1 ;;
    rd) case $2 in
        "$ART_REL"/*|.fleet/*|.claude/*|CLAUDE.md|*/CLAUDE.md) echo "規格與流程檔案不歸 rd 管，有問題請回報 BLOCKED"; return 1 ;;
        test/e2e/*|scripts/e2e.sh|compose.e2e.yml)
          # 合併主分支時發生衝突的檔案，一律由 rd 解決
          cat "$(feature_dir)/evidence/.conflicts" 2>/dev/null | has_line "$2" && return 0
          echo "e2e 由 qa 維護，避免為了通過而放寬測試"; return 1 ;;
        .gitleaks.toml|.gitleaksignore) echo "不能放寬機密掃描"; return 1 ;;
      esac ;;
  esac
  return 0
}
# 交接點：記下目前的 commit 與接手的角色，之後才能知道是哪個角色改了什麼
handoff_set() { printf '%s %s\n' "$(head_sha)" "$2" >"$1/evidence/.handoff"; } # dir role
# 使用者允許後，接手的角色一開始工作就換成新的交接點
handoff_accept() { [ ! -f "$1/evidence/.handoff-next" ] || mv "$1/evidence/.handoff-next" "$1/evidence/.handoff"; }
# 現在由誰負責。角色中斷、沒有正常交件時仍算在他身上，不會誤認是 lead 改的
handoff_role() { local x r=; read -r x r 2>/dev/null <"$1/evidence/.handoff" || true; echo "${r:-lead}"; }
# 從某個 commit 到現在被改過的檔案。合併 commit 只算人工修改的部分，不算自動合併的結果
touched_files() { # commit
  local c net
  net=$(gdiff --name-only --no-renames "$1" HEAD)
  # 歷史被改寫過（例如移除機密）就直接比較內容
  if ! git -C "$ROOT" merge-base --is-ancestor "$1" HEAD; then printf '%s\n' "$net"
  else git -C "$ROOT" rev-list --first-parent "$1..HEAD" "^$MAIN_REF" | while IFS= read -r c; do
    git -C "$ROOT" -c core.quotepath=off show --format= --name-only --no-renames --remerge-diff "$c" 2>/dev/null ||
      git -C "$ROOT" -c core.quotepath=off show --format= --name-only --no-renames -m --first-parent "$c"
  done | sort -u | while IFS= read -r c; do
    [ -z "$c" ] || ! printf '%s\n' "$net" | has_line "$c" || printf '%s\n' "$c"
  done; fi
  # 合併到一半、等待解決衝突時，工作目錄的內容是合併的結果
  git -C "$ROOT" rev-parse -q --verify MERGE_HEAD >/dev/null ||
    git -C "$ROOT" -c core.quotepath=off status --porcelain --no-renames --untracked-files=all | cut -c4-
}
role_violations() { # dir role：從上次交接到現在，這個角色改了不該改的檔案
  local d=$1 role=$2 from='' f why
  read -r from f 2>/dev/null <"$d/evidence/.handoff" || true
  if git -C "$ROOT" merge-base --is-ancestor "${from:-x}" HEAD 2>/dev/null; then :
  elif ! git -C "$ROOT" cat-file -e "${from:-x}^{commit}" 2>/dev/null; then from=$(base_sha); fi
  touched_files "$from" | sort -u |
    while IFS= read -r f; do
      # 例外檔自己寫的內容不會生效（見 fleetctl 的 allow_reason），不用在這裡擋
      case $f in ''|.fleet/compat-allow.txt|.fleet/security-allow.txt) continue ;; esac
      # 內容和主分支相同的檔案不算
      if git -C "$ROOT" diff --quiet "$MAIN_REF" -- "$f" 2>/dev/null && git -C "$ROOT" cat-file -e "$MAIN_REF:$f" 2>/dev/null; then continue; fi
      why=$(role_may "$role" "$f") || echo "${f}：$why"
    done
}

# ---- 以下只給 hook 使用 ----

# 讀取 hook 輸入。沒有啟用 fleet 的專案直接放行；啟用了但無法判斷時一律擋下。
hook_init() {
  INPUT=$(cat); ROLE=
  if ! command -v jq >/dev/null; then
    [ -f "${CLAUDE_PROJECT_DIR:-.}/.fleet/config.json" ] || exit 0
    block "需要 jq，請先安裝"
  fi
  local cwd rc=0
  cwd=$(printf '%s' "$INPUT" | jq -r '.cwd // empty') || block "無法解析 hook 輸入"
  case $(in_json .agent_type) in
    fleet:lead|lead) ROLE=lead ;;
    fleet:planner) ROLE=planner ;;
    fleet:rd) ROLE=rd ;;
    fleet:qa) ROLE=qa ;;
    fleet:reviewer) ROLE=reviewer ;;
  esac
  fleet_load "${cwd:-.}" || rc=$?
  if [ $rc = 1 ] && [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then rc=0; fleet_load "$CLAUDE_PROJECT_DIR" || rc=$?; fi
  if [ $rc = 1 ]; then
    case $ROLE in ''|lead) exit 0 ;; esac
    block "找不到 fleet 設定，無法確認權限"
  fi
}
in_json() { printf '%s' "$INPUT" | jq -r "$1 // empty"; }
block() { echo "fleet 已阻擋：$*" >&2; exit 2; }
# Stop 類的 hook 用 JSON 擋下。用離開碼 2 時，訊息裡剛好有 No such file 會被當成 hook 壞掉而放行
block_stop() { jq -n --arg r "$*" '{decision:"block",reason:$r}'; exit 0; }
ask_user() {
  jq -n --arg r "$*" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"ask",permissionDecisionReason:$r}}'
  exit 0
}
