#!/usr/bin/env bash
# PreToolUse(Bash)：擋下不該執行的指令，並在需要使用者同意時跳出確認。
# 這是第一層。push 的最後把關在 git 的 pre-push hook，合併的最後把關在 GitLab 權限。
HERE=$(cd "$(dirname "$0")" && pwd -P)
. "$HERE/lib.sh"
hook_init
CMD=$(in_json .tool_input.command)
US=$(printf '\037')

# 拆成簡單指令；bash -c、eval 與 $( ) 裡的內容也展開
split_cmd() { # 指令 深度
  local line rest
  printf '%s' "$1" | tr '\035' '\n' | LC_ALL=C awk -f "$HERE/words.awk" | while IFS= read -r line; do
    case $line in
      "$(printf '\036')"*) [ "$2" -gt 4 ] || split_cmd "${line#?}" $(($2 + 1)) ;;
      *) printf '%s\n' "$line"
        rest=$(printf '%s' "$line" | LC_ALL=C awk -F"$US" '{ for (i = 1; i < NF; i++) { p = $i; sub(/.*\//, "", p)
          if (p == "eval") { s = ""; for (j = i + 1; j <= NF; j++) s = s " " $j; print s; exit }
          if (p ~ /^(ba|z|da)?sh$/) for (j = i + 1; j < NF; j++) if ($j ~ /^-[a-z]*c$/) { print $(j + 1); exit } } }')
        if [ -n "$rest" ] && [ "$2" -le 4 ]; then split_cmd "$rest" $(($2 + 1)); fi ;;
    esac
  done
}
SEGS=$(split_cmd "$CMD" 0) || block "無法解析這個指令，請改用比較簡單的寫法"
NSEG=$(printf '%s\n' "$SEGS" | grep -c .)

# 憑證只給緊接著的那個指令用，主角色執行任何其他指令都會讓它失效。背景的子代理不影響
AGENT_ID=$(in_json .agent_id)
[ -n "$AGENT_ID" ] || grant_clear
F=$(feature_dir) || F=
CTL=$HERE/../bin/fleetctl
case $ROLE in planner|rd|qa|reviewer) [ -z "$F" ] || handoff_accept "$F" ;; esac

# 只保護 fleet 自己的檔案。先 cd 進需求目錄，或用變數組路徑時，指令裡會出現目錄名稱
case "$CMD $(in_json .cwd)" in *"$ART_REL"*) IN_ART=1 ;; *) IN_ART= ;; esac
protected_path() {
  local p=${1#"$ROOT"/}; p=${p#./}; p=${p%/}
  # 整個需求目錄或它的上層，以及從上一層用相對路徑指到的狀態檔
  case "$ART_REL/" in "$p"/*) return 0 ;; esac
  case $p in "$ART_REL"/*/*) ;; "$ART_REL"/*) return 0 ;; "${ART_REL##*/}"/*/state.json|"${ART_REL##*/}"/*/evidence*) return 0 ;; esac
  case $1 in *compat-allow.txt|*security-allow.txt|*/fleet/grant-*|*/fleet/approvals|*hooks/pre-push*) return 0 ;; esac
  [ -n "$IN_ART" ] || return 1
  case $1 in evidence|evidence/*|*/evidence|*/evidence/*|*state.json|*.current) ;; *) return 1 ;; esac
  # 寫出完整路徑、又不在需求目錄裡的，是專案自己的檔案
  case $1 in "$ART_REL"/*|*/"$ART_REL"/*|*'$'*|evidence*|state.json|.current|./*|../*|/*) return 0 ;; esac
  case $(in_json .cwd) in *"$ART_REL"*) return 0 ;; esac
  case $CMD in *cd\ *"$ART_REL"*) return 0 ;; esac
  return 1
}

check_git() {
  # 跳過 git 自己的選項，找到子指令
  while [ $# -gt 0 ]; do case $1 in
    -c) case ${2:-} in core.hooks[Pp]ath*|fleet.*) block "不可改變 git hooks 的位置" ;; esac; shift 2 || shift ;;
    -C|--git-dir|--work-tree|--namespace) shift 2 || shift ;;
    -*) shift ;;
    *) break ;; esac; done
  local sub=${1:-} a; [ $# -eq 0 ] || shift
  case $sub in
    config) for a in "$@"; do case $a in core.hooks[Pp]ath*|fleet.*) block "不可改變 git hooks 的位置" ;; esac; done ;;
    commit) for a in "$@"; do
        # 合併寫法的短參數，只看 -m、-F 之類帶值的參數之前
        case $a in --no-verify) block "不可跳過 git hooks" ;; --message*|--file*) break ;; --*) ;;
          -*) case ${a%%[mFcCt]*} in *n*) block "不可跳過 git hooks" ;; esac
            case $a in *[mF]*) break ;; esac ;; esac; done ;;
    push)
      local pos=0 ref='' b val=''
      for a in "$@"; do
        if [ -n "$val" ]; then val=; case $a in merge_request.*) block "請用 glab mr create 開 MR，才會經過檢查" ;; esac; continue; fi
        case $a in
        -o|--push-option) val=1 ;;
        -omerge_request.*|--push-option=merge_request.*) block "請用 glab mr create 開 MR，才會經過檢查" ;;
        --no-verify) block "不可跳過 git hooks" ;;
        --force|--force-with-lease*|--force-if-includes|--mirror|-f|-[a-np-z]*f|-f[a-z]*) block "不可 force push" ;;
        --all|--branches) block "請只 push 目前的分支" ;;
        -*) ;;
        *) pos=$((pos + 1)); [ $pos -lt 2 ] || { ref=$a; case $a in +*) block "不可 force push" ;; esac
            b=${a##*:}; ! is_main_name "${b#refs/heads/}" || block "不可直接 push 到主分支"; } ;;
      esac; done
      b=$(git -C "$ROOT" branch --show-current)
      case $ref in ''|HEAD) ! is_main_name "${b:-x}" || block "不可直接 push 到主分支" ;; esac
      "$CTL" install-hook >/dev/null 2>&1 || block "$("$CTL" install-hook 2>&1)" ;;
  esac
}
check_glab() {
  local all=" $* " group='' sub='' skip='' write='' get='' path='' target='' a
  case $all in *" --help "*|*" -h "*) return 0 ;; esac
  for a in "$@"; do
    if [ -n "$skip" ]; then
      [ "$skip" != method ] || case $a in GET|get) get=1 ;; *) write=1 ;; esac
      [ "$skip" != target ] || target=$a
      skip=; continue
    fi
    case $a in
      -R|--repo|-g|--group|--hostname|-H|--header) skip=1 ;;
      -b|--target-branch) skip=target ;;
      --target-branch=*) target=${a#*=} ;;
      -X|--method) skip=method ;;
      -XGET|--method=GET) get=1 ;;
      -X*|--method=*|-f*|-F*|--field*|--raw-field*|--input*) write=1 ;;
      --ready|-r) if [ "$group" = mr ] && [ -n "$F" ] && [ -n "$(open_questions "$F" 可假設)" ]; then block "還有待確認的假設，不能把 Draft 改成正式"; fi ;;
      -*) ;;
      *) if [ -z "$group" ]; then group=$a; elif [ -z "$sub" ]; then sub=$a; fi
        case $a in *merge_requests*) path=${a%%\?*} ;; esac ;;
    esac
  done
  case "$group $sub" in
    "mr merge"|"mr accept"|"mr approve") block "合併與核准 MR 由人在 GitLab 上執行" ;;
    "mr create"|"mr new"|"mr for") check_mr_create "$all" "$target" ;;
  esac
  if [ "$group" = api ]; then
    case $all in *"/merge "*|*"/merge?"*|*"/approve"*|*protected_branches*|*access_tokens*|*mergeRequestAccept*) block "不可用 API 繞過合併流程" ;; esac
    # 留言可以，建立或修改 MR 不行
    if [ -n "$write" ] && [ -z "$get" ]; then case $path in */merge_requests|*/merge_requests/|*/merge_requests/[0-9]*)
      case ${path##*/merge_requests} in /[0-9]*/*) ;; *) block "請用 glab mr create 開 MR，才會經過檢查" ;; esac ;; esac; fi
  fi
}
check_mr_create() {
  local b out dflt draft='' want=$MAIN_NAME
  b=$(git -C "$ROOT" branch --show-current)
  case $1 in *" --draft "*|*" --draft=true "*|*" --wip "*) draft=--draft ;; esac
  # 和 fleet 需求無關的分支（例如改文件）不受影響
  if [ -z "$ROLE" ] && ! "$CTL" owns HEAD >/dev/null 2>&1; then return 0; fi
  # 檢查是以主分支為基準，所以 MR 也要開到同一個分支
  dflt=$(git -C "$ROOT" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || dflt=
  case $b in fleet-retro/*) want=$("$CTL" nearest-base HEAD 2>/dev/null) || want=$MAIN_NAME ;; esac
  if [ -n "$2" ]; then [ "$2" = "$want" ] || block "MR 要開到 ${want}，請改用 --target-branch $want"
  elif [ -n "$dflt" ] && [ "${dflt#origin/}" != "$want" ]; then block "請加上 --target-branch ${want}，否則會開到 GitLab 的預設分支"; fi
  out=$(cd "$ROOT" && "$CTL" mr-check $draft 2>&1) || block "$out"
  [ "$(git -C "$ROOT" rev-parse -q --verify "refs/remotes/origin/$b")" = "$(head_sha)" ] ||
    block "GitLab 上的分支和驗證過的 commit 不同，請先執行 git push -u origin HEAD"
}
need_alone() { [ "$NSEG" = 1 ] || block "請單獨執行這個指令，不要和其他指令串在一起"; }
only_lead() { [ -z "$AGENT_ID" ] && { [ -z "$ROLE" ] || [ "$ROLE" = lead ]; } || block "只有 lead 可以請使用者同意"; }
check_ctl() {
  local sub=${1:-}; [ $# -eq 0 ] || shift
  case $sub in
    approve) only_lead; need_alone; [ -n "$F" ] || return 0
      grant_add "approve $(sha256 "$F/spec.md" 2>/dev/null)"
      ask_user "核准規格並開始自動執行？請先看過 ${F#"$ROOT"/}/spec.md" ;;
    bounce-reset) only_lead; need_alone; grant_add "bounce-reset"
      ask_user "已達退回上限，確定要繼續嘗試？" ;;
    compat-allow) only_lead; need_alone; grant_add "compat-allow ${1:-} | ${2:-}"
      ask_user "同意這項不相容改動？
${1:-}
原因：${2:-}
舊版 app 或仍在線上的舊程式可能因此失敗，請先確認已經沒有人使用。" ;;
    security-allow) only_lead; need_alone; grant_add "security-allow ${1:-} | ${2:-}"
      ask_user "同意這項安全例外？
${1:-}
原因：${2:-}
請確認是誤判，或風險可以接受。如果是真的金鑰，應該更換，而不是同意例外。" ;;
    repro) if [ "${1:-}" = --skip ]; then only_lead; need_alone; grant_add "repro-skip ${2:-}"
        ask_user "這個 bug 沒有自動重現就要繼續修？略過後無法證明真的修好。原因：${2:-}"; fi ;;
    verdict) [ "$ROLE" = reviewer ] || block "只有 reviewer 可以記錄審核結論" ;;
  esac
}

check_prog() { # 程式 參數…
  local prog=$1 a; shift
  case $prog in
    git) check_git "$@" ;;
    glab) check_glab "$@" ;;
    fleetctl) check_ctl "$@" ;;
    rm|mv|cp|tee|truncate|ln|sed|install|dd)
      # cp 只看目的地，複製出去沒關係
      if [ "$prog" = cp ] && [ $# -gt 1 ]; then case " $* " in *" -t "*|*--target-directory*) ;; *) shift $(($# - 1)) ;; esac; fi
      for a in "$@"; do
        ! protected_path "$a" || { [ "$prog" = sed ] && case " $* " in *" -i"*) false ;; *) true ;; esac; } || block "流程狀態只能用 fleetctl 更新"
      done ;;
  esac
}
# 用 < <( ) 而不是 << 傳資料，因為後者會寫暫存檔，磁碟滿時會讀到空內容
done_n=0
while IFS= read -r seg; do
  [ -n "$seg" ] || continue
  done_n=$((done_n + 1))
  w=(); IFS=$US read -r -a w < <(printf '%s\n' "$seg") || true
  [ ${#w[@]} -gt 0 ] || block "無法解析這個指令，請改用比較簡單的寫法"
  # 重新導向的目標
  for ((i = 0; i + 1 < ${#w[@]}; i++)); do
    if [ "${w[i]}" = ">" ] && protected_path "${w[i + 1]}"; then block "流程狀態只能用 fleetctl 更新"; fi
  done
  first=; found=
  for ((i = 0; i < ${#w[@]}; i++)); do
    p=${w[i]##*/}
    if [ -z "$first" ]; then case ${w[i]} in [A-Za-z_]*=*|-*|if|then|else|elif|while|until|do|!|time) ;; *) first=$p ;; esac; fi
    # 前面可能有 timeout、nice、find -exec 之類的前綴，所以每個位置都看。只是顯示或搜尋文字的指令除外
    case $first in echo|printf|grep|egrep|rg|man|which|type|cat|ls|head|tail|less|wc|diff|jq) continue ;; esac
    case ${w[i]} in CLAUDECODE|CLAUDECODE=*) block "不可改變 CLAUDECODE，它用來分辨是不是 AI 在執行" ;; esac
    case $p in git|glab|fleetctl|rm|mv|cp|tee|truncate|ln|sed|install|dd)
      # git 的參數裡可能出現其他程式名稱，例如 git rm，只需要看最前面那一個
      [ -z "$found" ] || continue
      found=1; check_prog "$p" "${w[@]:i+1}" ;; esac
  done
done < <(printf '%s\n' "$SEGS")
[ "$done_n" = "$NSEG" ] || block "無法完整檢查這個指令，請確認磁碟還有空間"
exit 0
