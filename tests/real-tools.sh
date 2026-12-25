#!/usr/bin/env bash
# 用真正的 gitleaks、gosec、govulncheck 確認安全檢查抓得到東西。預設用 go run 下載，需要網路。
# 可用 TOOLS 指定已安裝的版本，例如 TOOLS='{"gitleaks":"gitleaks"}' tests/real-tools.sh
set -u
P=$(cd "$(dirname "$0")/../plugins/fleet" && pwd -P); T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
export PATH="$P/bin:$PATH" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
fail=0
expect() { # 說明 離開碼 要出現的文字 指令…
  local d=$1 want=$2 text=$3 rc=0 out; shift 3; out=$("$@" 2>&1 </dev/null) || rc=$?
  case $out in *"$text"*) ;; *) rc=x ;; esac
  if [ "$rc" = "$want" ]; then echo "✓ $d"; else fail=1; echo "✗ $d"; printf '%s\n' "$out" | tail -8; fi
}
commit() { git add -A && git commit -qm x; }
# 執行時才組出假的 token，避免這個檔案本身被掃到
tok="glpat-$(printf 'x8Kq2Lm9Zt4Rw7Yp1Nc%s' 5)"
cd "$T" && git init -q -b main app && cd app || exit 1
printf 'module example.com/app\n\ngo 1.21\n' >go.mod
printf 'package app\n\nfunc Add(a, b int) int { return a + b }\n' >a.go; fleetctl init >/dev/null
jq --argjson t "${TOOLS:-{\}}" '.tools=$t | .require_worktree=false' .fleet/config.json >c && mv c .fleet/config.json; commit
fleetctl new - real >/dev/null; git switch -q -c work; B=$(git rev-parse HEAD)
reset() { git reset -q --hard "$B"; }
printf 'package app\n\nfunc Sub(a, b int) int { return a - b }\n' >b.go; commit
expect "乾淨的程式通過" 0 "PASS security" fleetctl test security; reset
echo "token=$tok" >x.txt; commit; git rm -q x.txt; commit
expect "加入後又刪掉的機密" 1 "gitleaks gitlab-pat x.txt" fleetctl test security; reset
echo "token=$tok # gitleaks:allow" >x.txt; commit
expect "用註解略過無效" 1 "gitleaks gitlab-pat x.txt" fleetctl test security; reset
git switch -q -c side; echo 1 >s.txt; commit; git switch -q work; echo 2 >w.txt; commit
git merge -q --no-commit side; echo "token=$tok" >m.txt; git add -A; git commit -qm merge
expect "合併 commit 帶入的機密" 1 "gitleaks gitlab-pat m.txt" fleetctl test security; reset
printf 'package app\n\nimport "os/exec"\n\nfunc Run(s string) error { return exec.Command("sh", "-c", s).Run() } // #nosec\n' >b.go; commit
expect "gosec 的弱點，#nosec 無效" 1 "gosec G204 b.go" fleetctl test security; reset
F=$(ls -d tmp/fleet/*-real); { echo "# 規格"; echo AC-1; echo "token=$tok"; } >"$F/spec.md"
expect "MR 描述含有機密" 1 "含有機密" fleetctl mr-body
[ $fail = 0 ] && echo 全部通過; exit $fail
