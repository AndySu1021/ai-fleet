# shellcheck shell=bash
# 安全檢查。由 fleetctl 載入。
# 每個問題輸出一行「F<TAB>ID」，全部完成才輸出「OK」。工具無法執行也算一個問題，不會默默略過。

# 固定版本，讓每個人的結果相同。可在主分支的 .fleet/config.json 用 tools 覆蓋
tool_cmd() {
  local d
  case $1 in
    gitleaks) d='go run github.com/zricethezav/gitleaks/v8@v8.30.1' ;;
    gosec) d='go run github.com/securego/gosec/v2/cmd/gosec@v2.31.0' ;;
    govulncheck) d='go run golang.org/x/vuln/cmd/govulncheck@v1.11.0' ;;
  esac
  printf '%s' "$CFG" | jq -r --arg n "$1" --arg d "$d" '.tools[$n] // $d'
}
run_tool() { # dir name args…
  local dir=$1 cmd; cmd=$(tool_cmd "$2"); shift 2
  (cd "$dir" && GOFLAGS='' GOWORK=off bash -c "$cmd \"\$@\"" _ "$@")
}
is_skipped() { printf '%s' "$CFG" | jq -e --arg n "$1" '(.skip_checks // []) | index($n) != null' >/dev/null; }
# ID 會放進指令與「 | 」分隔的檔案，去掉有特殊意義的字元
clean_id() { tr -d "\`\$\"'\\\\;&|<>" | tr '\t' ' ' | sed 's/[[:space:]]*$//'; }
finding() { printf 'F\t%s\n' "$(printf '%s' "$*" | clean_id)"; }
broken() { finding "$1 無法執行"; }

leaks() { # dir log-opts：輸出含有原始內容，只能在管線中處理，不可寫進檔案或紀錄
  local out
  out=$(run_tool "$1" gitleaks git --log-opts="$2" --no-banner --ignore-gitleaks-allow --exit-code 0 \
    --log-level error --report-format json --report-path - . 2>/dev/null) || return 1
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || return 1
  printf '%s' "$out"
}
scan_secrets() { # dir base
  local each all tree squash
  # 範圍無效時 gitleaks 仍會回報沒有問題，所以先自己確認
  git -C "$1" rev-list "$2..HEAD" >/dev/null 2>&1 || { broken gitleaks; return; }
  # 每一個 commit 都掃，後來刪掉的也算，因為 push 後歷史裡仍看得到
  each=$(leaks "$1" "$2..HEAD") || { broken gitleaks; return; }
  # 合併 commit 的內容不會出現在上面，所以把整個分支壓成一個 commit 再掃一次
  tree=$(git -C "$1" rev-parse "HEAD^{tree}") &&
    squash=$(GIT_AUTHOR_NAME=fleet GIT_AUTHOR_EMAIL=fleet@localhost GIT_COMMITTER_NAME=fleet GIT_COMMITTER_EMAIL=fleet@localhost \
      git -C "$1" commit-tree "$tree" -p "$2" -m squash) &&
    all=$(leaks "$1" "-1 $squash") || { broken gitleaks; return; }
  { printf '%s' "$each"; printf '%s' "$all"; } | jq -rs '
    .[0] as $e | ($e | map([.RuleID, .File, .Secret])) as $seen
    | ($e[] | "gitleaks \(.RuleID) \(.File) 第 \(.StartLine) 行 \(.Commit[0:12])"),
      (.[1][] | select([.RuleID, .File, .Secret] as $k | $seen | index([$k]) == null)
        | "gitleaks \(.RuleID) \(.File) 第 \(.StartLine) 行 合併時加入")' |
    while IFS= read -r l; do finding "$l"; done
}
scan_text() { # 掃描 stdin 的文字，例如 MR 描述。有機密時回傳 1，無法執行回傳 2
  local out
  is_skipped gitleaks && return 0
  out=$(run_tool "$ROOT" gitleaks stdin --no-banner --ignore-gitleaks-allow --exit-code 0 --log-level error \
    --report-format json --report-path - 2>/dev/null) || return 2
  printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1 || return 2
  printf '%s' "$out" | jq -r '.[] | "- 第 \(.StartLine) 行：\(.RuleID)"'
  [ "$(printf '%s' "$out" | jq length)" = 0 ]
}

# 這次改動的行：{"檔案": [[起, 迄], …]}
added_ranges() {
  gdiff -U0 "$2" HEAD -- '*.go' | awk '
    /^\+\+\+ b\// { f = substr($0, 7); sub(/\t$/, "", f); next }   # 檔名含空白時 git 會在後面加 tab
    /^@@ / { split($3, a, ","); s = substr(a[1], 2) + 0; n = (a[2] == "") ? 1 : a[2] + 0; if (n > 0) print f "\t" s "\t" s + n - 1 }' |
    jq -Rn '[inputs | split("\t") | {f: .[0], r: [(.[1] | tonumber), (.[2] | tonumber)]}] | group_by(.f) | map({key: .[0].f, value: map(.r)}) | from_entries'
}
go_modules() { cfg '(.go_modules // ["."])[]'; }
scan_code() { # 只看這次改動的行，中度以上的問題
  local out ranges real m rule f line rest h
  [ "$(cd "$1" && git rev-parse HEAD)" = "$(head_sha)" ] || { broken gosec; return; }
  real=$(cd "$1" && pwd -P)
  ranges=$(added_ranges "$1" "$2") || { broken gosec; return; }
  [ "$ranges" != '{}' ] || return 0
  while IFS= read -r m; do
    out=$(run_tool "$1/$m" gosec -fmt=json -no-fail -nosec -exclude-generated ./... 2>/dev/null </dev/null) || { broken gosec; continue; }
    # 沒有掃到任何檔案也視為失敗
    printf '%s' "$out" | jq -e 'has("Issues") and ((."Golang errors" // {}) | length) == 0 and .Stats.files > 0' >/dev/null 2>&1 || { broken gosec; continue; }
    printf '%s' "$out" | jq -r --arg d "$real/" --argjson r "$ranges" '(.Issues // [])[]
      | select(.severity != "LOW" and .confidence != "LOW")
      | (.file | ltrimstr($d)) as $f | (.line | split("-") | map(tonumber)) as $l
      | select(any(($r[$f] // [])[]; .[0] <= $l[-1] and $l[0] <= .[1]))
      | [.rule_id, $f, $l[0], .details] | @tsv' |
      while IFS="$(printf '\t')" read -r rule f line rest; do
        # 加上該行內容的雜湊，同意一處不會連帶放行同檔案的其他地方
        h=$(sed -n "${line}p" "$real/$f" | tr -d '[:space:]' | sha256 | cut -c1-8)
        finding "gosec $rule $f $h $rest"
      done
  done < <(go_modules)
}
scan_vulns() { # 只列程式真的會呼叫到的漏洞
  local out m
  while IFS= read -r m; do
    out=$(run_tool "$1/$m" govulncheck -format json ./... 2>/dev/null </dev/null) || { broken govulncheck; continue; }
    printf '%s' "$out" | jq -es 'any(.[]; has("config"))' >/dev/null 2>&1 || { broken govulncheck; continue; }
    printf '%s' "$out" | jq -rs '[.[] | .finding // empty | select(.trace[0].function) | "govulncheck \(.osv) \(.trace[0].module)\(if .fixed_version then "（\(.fixed_version) 已修正）" else "" end)"] | unique[]' |
      while IFS= read -r l; do finding "$l"; done
  done < <(go_modules)
}
# 檢查本身的設定被改時要由使用者確認。ID 含內容雜湊，同意後再改就要重新同意
scan_gate_files() {
  local f h
  for f in .fleet/config.json scripts/e2e.sh compose.e2e.yml .gitleaks.toml .gitleaksignore; do
    git -C "$1" diff --quiet "$2" HEAD -- "$f" && continue
    h=$(git -C "$1" rev-parse -q --verify "HEAD:$f" | cut -c1-8) || h=
    finding "檢查設定被修改 $f ${h:-已刪除}"
  done
}

security_findings() ( # dir base。任何一步失敗就不會輸出 OK，只能由 run_security 呼叫（需要 set -eo pipefail 生效）
  if is_skipped gitleaks; then :; else scan_secrets "$@"; fi
  if is_skipped gosec; then :; else scan_code "$@"; fi
  if is_skipped govulncheck; then :; else scan_vulns "$@"; fi
  scan_gate_files "$@"
  { fcheck auth "$1" "$2" || broken API登入檢查; } | grep -v '^OK$' || true
  echo OK
)
