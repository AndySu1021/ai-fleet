#!/usr/bin/env bash
# 測試 fleetctl 與所有 hook。需要 bash、git、jq、go。用法：tests/run.sh
# 掃描工具用替身，真正的工具由 tests/real-tools.sh 測試。
# 新增檢查時，除了「正常會通過」，一定要加「只缺這一項就會失敗」，並在 tests/mutate.sh 加一筆。
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd -P)
P=$HERE/plugins/fleet; S=$P/scripts
# 路徑故意包含空白
TMP=$(mktemp -d); TMP=$(cd "$TMP" && pwd -P); trap 'rm -rf "$TMP"' EXIT; T="$TMP/a b"; mkdir "$T"
export PATH="$P/bin:$PATH" CLAUDE_PROJECT_DIR="$T/app" CLAUDECODE=1
export GOCACHE=${GOCACHE:-$(go env GOCACHE)} HOME="$T"
git config --global user.email t@example.com; git config --global user.name t
git config --global init.defaultBranch main; git config --global advice.detachedHead false
pass=0; fail=0
good() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "✗ $1"; printf '%s\n' "$OUT" | head -6 | sed 's/^/    /'; [ -z "${FAILFAST:-}" ] || exit 1; }
ok() { # 說明 預期離開碼 指令…
  local d=$1 want=$2 rc=0; shift 2; OUT=$("$@" 2>&1 </dev/null) || rc=$?
  if [ "$rc" = "$want" ]; then good; else bad "${d}（預期 ${want}，得到 ${rc}）"; fi
}
says() { case $OUT in *"$2"*) good ;; *) bad "$1：輸出沒有「$2」" ;; esac; }
silent() { case $OUT in *"$2"*) bad "$1：輸出不該有「$2」" ;; *) good ;; esac; }
q() { "$@" >/dev/null 2>&1 </dev/null; }

hook() { # script role jq-filter [jq args]
  local s=$1 r=$2 f=$3; shift 3
  jq -n --arg cwd "$PWD" --arg r "$r" "$@" "{cwd:\$cwd,agent_type:\$r} + $f" | "$S/$s"
}
sh_() { hook guard-bash.sh "$1" '{tool_name:"Bash",tool_input:{command:$c}}' --arg c "$2"; }
file() { hook guard-paths.sh "$1" '{tool_name:"Write",tool_input:{file_path:$p}}' --arg p "$2"; }
agent() { hook guard-agent.sh fleet:lead '{tool_name:"Agent",tool_input:{subagent_type:$t}}' --arg t "$1"; }
send() { hook guard-agent.sh fleet:lead '{tool_name:"SendMessage",tool_input:{to:"rd"}}'; }
jira() { hook guard-jira.sh "$1" '{tool_name:$t,tool_input:{body:"留言內容-XYZ"}}' --arg t "$2"; }
stop() { hook retro-gate.sh fleet:lead '{stop_hook_active:$a,hook_event_name:"Stop"}' --argjson a "$1"; }
sub() { hook role-gate.sh "fleet:$1" '{agent_id:$i,last_assistant_message:$m}' --arg i "$2" --arg m "$3"; } # 角色 id 訊息
blocks() { ok "$1" 0 "${@:3}"; says "$1" '"decision": "block"'; says "$1" "$2"; } # 說明 理由 指令…
frees() { ok "$1" 0 "${@:2}"; silent "$1" '"block"'; }
# 使用者在確認視窗按同意：先經過 hook，再執行指令
granted() { local c="fleetctl"; for a in "$@"; do c="$c '$a'"; done; q sh_ fleet:lead "$c"; fleetctl "$@"; }
sec_table() { local i; for i in 1 2 3 4 5 6 7 8 9 10; do echo "| SEC-$i | 不適用 | 測試 |"; done; }
review() { { echo "commit：$(git rev-parse HEAD)"; echo "結論：PASS"; sec_table; printf '%s\n' "$@"; } >"$F/review.md"; }
spec() { printf '# 規格\n- **AC-1** x\n' >"$F/spec.md"; echo plan >"$F/plan.md"; }
commit() { git add -A && git commit -qm "${1:-x}"; }
start() { # key slug [--bug]：建立需求並走到可以派 rd
  q fleetctl done; q git switch -q main; q fleetctl new "$@"; F=tmp/fleet/$1-$2
  git switch -q --no-track -c "fleet/$1-$2" origin/main; spec; q granted approve
}
finish() { q fleetctl verify; review "$@"; q fleetctl verdict pass; } # 走到可以 push
MR='glab mr create --title x --description y --yes'

OUT=$(cd "$P/tools/fleetcheck" && go vet . 2>&1 && go test ./... 2>&1) && good || bad "fleetcheck 的測試"
OUT=$(LC_ALL=C grep -nE '\$[A-Za-z_][A-Za-z0-9_]*[^ -~	]' "$P/bin/fleetctl" "$S"/*.sh "$HERE"/tests/*.sh | grep -v 'grep -nE') && bad "變數後面緊接中文字，macOS 的 bash 3.2 會出錯，要寫成 \${var}" || good

mkdir "$TMP/fake"
reset_tools() { echo '[]' >"$TMP/fake/gitleaks.json"; echo '{"Issues":[],"Stats":{"files":1}}' >"$TMP/fake/gosec.json"; echo '{"config":{}}' >"$TMP/fake/govulncheck.json"; : >"$TMP/fake/calls"; }
reset_tools
# 替身會記錄參數，並檢查必要的參數有沒有帶到
cat >"$TMP/fake/tool" <<EOF
#!/usr/bin/env bash
n=\$1; shift; echo "\$n \$*" >>"$TMP/fake/calls"
case \$n in
  gitleaks) [ "\$1" != stdin ] || { grep -q SECRET-IN-TEXT && echo '[{"RuleID":"text","StartLine":1}]' || echo '[]'; exit 0; }
    case " \$* " in *" --ignore-gitleaks-allow "*) ;; *) exit 3 ;; esac ;;
  gosec) case " \$* " in *" -nosec "*) ;; *) exit 3 ;; esac ;;
esac
cat "$TMP/fake/\$n.json"
EOF
chmod +x "$TMP/fake/tool"
TOOLS=$(jq -n --arg t "$TMP/fake/tool" '{gitleaks:($t+" gitleaks"),gosec:($t+" gosec"),govulncheck:($t+" govulncheck")}')

# ==== 沒有啟用 fleet 的專案：完全不受影響 ====
mkdir "$T/other"; cd "$T/other" && git init -q; CLAUDE_PROJECT_DIR=$T/other
ok "未啟用的專案不擋 push" 0 sh_ "" "git push origin main"
ok "未啟用的專案不擋檔案" 0 file "" "$T/other/a.go"
ok "未初始化時會說明" 1 fleetctl status; says "未初始化" "/fleet:init"
CLAUDE_PROJECT_DIR=$T/app

# ==== 主分支叫 master 的專案 ====
git init -q -b master "$T/old"; cd "$T/old"; CLAUDE_PROJECT_DIR=$T/old; echo x >a; commit a
ok "master 專案可以初始化" 0 fleetctl init; silent "沒有設定問題" "有問題"; ok "填入偵測到的主分支" 0 test "$(jq -r .main_branch .fleet/config.json)" = master
ok "初始化後能正常工作" 0 sh_ "" "ls"; ok "狀態指令能用" 1 fleetctl status; says "只是還沒有需求" "沒有進行中的需求"
sed 's/master/nope/' .fleet/config.json >c && mv c .fleet/config.json; ok "設定錯誤時仍能執行指令來修" 0 sh_ "" "git fetch origin"; ok "也能改設定檔" 0 file "" "$T/old/.fleet/config.json"
ok "但防護還在" 2 sh_ "" "git push origin master"; CLAUDE_PROJECT_DIR=$T/app

# ==== init ====
git init -q --bare "$T/origin.git"; git clone -q "$T/origin.git" "$T/app" 2>/dev/null; cd "$T/app" || exit 1
printf 'module example.com/app\n\ngo 1.25.3\n' >go.mod; printf 'bin/' >.gitignore; mkdir docs; echo keep >docs/a.md
printf 'package app\n\nfunc Add(a, b int) int { return a + b }\n' >app.go
printf 'package app\n\nimport "testing"\n\nfunc TestAdd(t *testing.T) {\n\tif Add(1, 2) != 3 {\n\t\tt.Fatal("x")\n\t}\n}\n' >app_test.go
echo mine >compose.e2e.yml; commit before-fleet; OLD=$(git rev-parse HEAD)
ok "init" 0 fleetctl init; says "不覆蓋" "略過（已存在）：compose.e2e.yml"
ok "既有檔案保留" 0 grep -qx mine compose.e2e.yml
ok "不放 CI" 1 test -e .gitlab-ci.yml
ok "gitignore 沒有黏在一起" 0 grep -qx 'bin/' .gitignore
ok "tmp/fleet 被忽略" 0 git check-ignore -q tmp/fleet/x
ok "docs 沒被動到" 0 test "$(ls docs)" = a.md
ok "init 可重複執行" 0 fleetctl init
ok "pre-push 已安裝" 0 test -x .git/hooks/pre-push
printf 'echo RUN >>%s/e2e.runs\nexit 0\n' "$TMP" >scripts/e2e.sh
jq --argjson t "$TOOLS" '.tools=$t | .commands.unit="go test ./..." | .jira_base_url="https://x.atlassian.net/" | .require_worktree=false' .fleet/config.json >c && mv c .fleet/config.json
commit init; CLAUDECODE='' git push -q origin main 2>/dev/null; git fetch -q; git remote set-head origin main
ok "remote 有 main" 0 git rev-parse -q --verify origin/main

# ==== 建立與接續需求 ====
ok "還沒有需求時不能派工" 2 agent fleet:planner
ok "slug 格式" 1 fleetctl new PROJ-1 "Bad Name"
ok "Jira 格式" 1 fleetctl new proj1 x
ok "沒票的需求" 0 fleetctl new - export-csv
ok "沒票的需求不重複建立" 1 fleetctl new - export-csv; says "指引" "fleetctl use export-csv"
ok "用短名接續" 0 fleetctl use export-csv
ok "一個目錄一次一個需求" 1 fleetctl new PROJ-12 export-csv; says "說明" "另開 worktree"
q fleetctl done
ok "有票的需求" 0 fleetctl new PROJ-12 export-csv; F=tmp/fleet/PROJ-12-export-csv
ok "同一張票不重複建立" 1 fleetctl new PROJ-12 other
ok "PROJ-1 不會對應到 PROJ-12" 1 fleetctl use PROJ-1
ok "用票號接續" 0 fleetctl use PROJ-12; says "狀態" "階段：clarify"
ok "範本的說明不算問題或紀錄" 0 fleetctl status; says "0 題" "擋開工 0 題，可假設 0 題"; says "0 筆" "插手紀錄：0"; silent "格式" "看不懂"
ok "工作目錄仍乾淨" 0 test -z "$(git status --porcelain)"
ok "更正類型" 0 fleetctl type bug; ok "放入 bug 範本" 0 grep -q 根本原因 $F/spec.md; q fleetctl type feature

# ==== 問題格式：看不懂就擋下 ====
Q0=$(cat $F/questions.md); spec
setq() { printf '%s\n%s\n' "$Q0" "$1" >$F/questions.md; }
for l in '- [ ] Q1 [擋開工][業務] 上限？' '* [ ] Q1 [擋開工][業務] 上限？' '- [ ] Q1 【擋開工】[業務] 上限？' '- [ ] Q3 幣別？' \
  '- [ ] Q1 [擋開工][業務] 上限？ <!-- 等 PM -->' '1. [ ] Q1 [擋開工][業務] 上限？' 'Q1：上限？'; do
  setq "$l"; ok "不能核准：$l" 1 granted approve; done
setq '- [x] Q1 [擋開工][業務] 上限？
  - 答案：一萬
- [ ] Q2 [可假設][業務] 編碼？'
ok "正確格式沒有問題" 0 fleetctl status; silent "格式" "看不懂"; says "1 題" "可假設 1 題"

# ==== 核准 ====
rm $F/spec.md; ok "沒有規格不能核准" 1 granted approve
cp "$P/skills/spec/template.md" $F/spec.md; ok "必填沒填不能核准" 1 granted approve; says "必填" "未填的欄位"
spec
ok "沒經過確認視窗不能核准" 1 fleetctl approve; says "說明" "確認視窗"
ok "核准會跳出確認" 0 sh_ fleet:lead "fleetctl approve"; says "ask" '"permissionDecision": "ask"'
ok "加引號一樣會跳出" 0 sh_ fleet:lead 'fleetctl "approve"'; says "ask" '"ask"'
ok "換行寫法一樣會跳出" 0 sh_ fleet:lead 'fleetctl \
  approve'; says "ask" '"ask"'
ok "其他指令會讓憑證失效" 0 sh_ fleet:lead "ls"; ok "失效後不能核准" 1 fleetctl approve
q sh_ fleet:lead "fleetctl approve"; q hook guard-bash.sh Explore '{agent_id:"e1",tool_name:"Bash",tool_input:{command:"ls"}}'; ok "背景子代理執行指令不影響同意" 0 fleetctl approve; jq '.spec_sha="" | .phase="clarify"' $F/state.json >c && mv c $F/state.json
ok "子代理不能請求核准" 2 hook guard-bash.sh Explore '{agent_id:"e1",tool_name:"Bash",tool_input:{command:"fleetctl approve"}}'
for c in "git status && fleetctl approve" "fleetctl approve; ls" "git status
fleetctl approve"; do ok "不能夾在其他指令：$c" 2 sh_ fleet:lead "$c"; done
ok "用完整路徑也要確認" 0 sh_ fleet:lead "$P/bin/fleetctl approve"; says "ask" '"ask"'
ok "包在 bash -c 也要確認" 2 sh_ fleet:lead "bash -c 'fleetctl approve'"
ok "rd 不能核准" 2 sh_ fleet:rd "fleetctl approve"
q sh_ fleet:lead "fleetctl approve"; echo more >>$F/spec.md; ok "視窗出現後改規格就失效" 1 fleetctl approve
ok "規格未核准不能派 planner" 2 agent fleet:planner
ok "核准" 0 granted approve
ok "可派 planner" 0 agent fleet:planner
echo x >>$F/spec.md; ok "核准後改規格就失效" 2 agent fleet:planner; ok "也不能叫回角色" 2 send
ok "重新核准" 0 granted approve

# ==== 派工順序與角色邊界 ====
rm $F/plan.md; git switch -q --no-track -c fleet/PROJ-12-export-csv origin/main
ok "沒有計畫不能派 rd" 2 agent fleet:rd; echo plan >$F/plan.md
git switch -q main; ok "不在正確分支不能派 rd" 2 agent fleet:rd; git switch -q fleet/PROJ-12-export-csv
ok "可以派 rd" 0 agent fleet:rd
for t in fork general-purpose ""; do ok "不能派 $t" 2 agent "$t"; done
ok "可以派 Explore" 0 agent Explore
ok "單元測試沒過不能派 qa" 2 agent fleet:qa
printf 'package app\n\nfunc Add(a, b int) int { return a - b }\n' >app.go
blocks "沒 commit 不能交件" "commit" sub rd a DONE; commit broken
blocks "測試失敗不能交件" "FAIL" sub rd a DONE
frees "BLOCKED 可以結束" sub rd z "**BLOCKED** 規格矛盾"
fleetctl blocked "規格矛盾" >/dev/null; frees "用指令回報 BLOCKED" sub rd z "已回報"; ok "lead 看得到原因" 0 fleetctl status; says "原因" "規格矛盾"
q agent fleet:rd; ok "再次派工後清除" 0 fleetctl status; silent "原因" "規格矛盾"; echo "// more" >>app.go; commit more
blocks "第三次仍擋下" "FAIL" sub rd a DONE; frees "擋 3 次後放行" sub rd a DONE
ok "放行後仍不能派 qa" 2 agent fleet:qa
ok "放行後可以再派 rd，不會誤認是 lead 改的" 0 agent fleet:rd; silent "不需要詢問" "ask"
printf 'package app\n\nfunc Add(a, b int) int { return a + b }\n\n// v2\n' >app.go; commit fixed
frees "修好後可以交件" sub rd b DONE
echo "package app" >late.go; blocks "已有通過紀錄後又留下未 commit 的檔案" "commit" sub rd b2 DONE; rm late.go
echo x >>.fleet/config.json; blocks "用 Bash 改設定會被發現" ".fleet/config.json" sub rd c DONE; git checkout -q .fleet/config.json
ok "可以派 qa" 0 agent fleet:qa
sed 's/v2/v3/' app.go >c && mv c app.go; blocks "qa 用 Bash 改產品程式會被發現" "app.go" sub qa d "PASS"
commit sneaky; blocks "commit 了也一樣" "app.go" sub qa d "PASS"; git reset -q --hard HEAD~1
mkdir -p test/e2e; echo '//go:build e2e' >test/e2e/x_test.go; echo 'package e2e' >>test/e2e/x_test.go; commit e2e
frees "qa 改測試沒問題" sub qa e "PASS"
echo "// hack" >>app.go; ok "不是由 rd 改的程式要問使用者" 0 agent fleet:rd; says "ask" '"permissionDecision": "ask"'; says "指出檔案" "app.go"
git stash -q; q fleetctl test unit; q git stash pop; q agent fleet:rd; ok "拒絕後沒有還原，下次仍會問" 0 agent fleet:rd; says "ask" '"ask"'; ok "沒 commit 不能派 qa" 2 agent fleet:qa
git commit -qam human; q fleetctl test unit; q fleetctl test security; ok "commit 了也會問" 0 agent fleet:qa; says "ask" '"ask"'
frees "使用者允許後，不算在 qa 身上" sub qa h1 PASS; git reset -q --hard HEAD~1
A=$PWD
while read -r want role path; do ok "$role → $path" "$want" file "${role#-}" "$A/$path"; done <<EOF
0 fleet:lead $F/spec.md
2 fleet:lead .fleet/rules/rd.md
2 fleet:lead CLAUDE.md
2 fleet:lead .fleet/config.json
2 fleet:lead app.go
2 fleet:lead $F/state.json
0 fleet:planner $F/plan.md
2 fleet:planner $F/spec.md
0 fleet:rd app.go
0 fleet:rd internal/new/dir/x.go
2 fleet:rd $F/spec.md
2 fleet:rd test/e2e/e2e_test.go
2 fleet:rd .fleet/config.json
2 fleet:rd .gitleaks.toml
2 fleet:rd ../other/x.go
0 fleet:qa test/e2e/new_test.go
0 fleet:qa internal/a_test.go
2 fleet:qa app.go
0 fleet:reviewer $F/review.md
2 fleet:reviewer app.go
0 - app.go
2 - $F/evidence/e2e.json
2 - .fleet/security-allow.txt
EOF
ln -s "$T/other" link; ok "符號連結不能逃出專案" 2 file fleet:rd "$A/link/x.go"; rm link

# ==== verify ====
echo dirty >x; ok "有未 commit 的檔案不能測" 1 fleetctl test e2e; ok "也不能 verify" 1 fleetctl verify; rm x
q fleetctl test unit; q fleetctl test security; q fleetctl test e2e
ok "沒在乾淨環境驗證不能派 reviewer" 2 agent fleet:reviewer
ok "verify" 0 fleetctl verify; says "三項都跑" "PASS security"; says "e2e" "PASS e2e"
ok "暫時的 checkout 已移除" 1 grep -q checkout <<<"$(git worktree list)"
ok "可以派 reviewer" 0 agent fleet:reviewer
echo x >dirty.txt; ok "有未 commit 的檔案不能派 reviewer" 2 agent fleet:reviewer; says "說明" "未 commit"; rm dirty.txt
echo secret.txt >>.git/info/exclude; echo x >secret.txt
printf 'package app\n\nimport (\n\t"os"\n\t"testing"\n)\n\nfunc TestLocal(t *testing.T) {\n\tif _, err := os.Stat("secret.txt"); err != nil {\n\t\tt.Fatal(err)\n\t}\n}\n' >local_test.go; commit local
ok "依賴本機檔案：原目錄會過" 0 fleetctl test unit; ok "乾淨環境不會過" 1 fleetctl verify; says "說明" "少 commit 了檔案"
git reset -q --hard HEAD~1

# ==== 設定以主分支為準 ====
jq '.commands.unit="true" | .commands.e2e="true" | .tools={}' .fleet/config.json >c && mv c .fleet/config.json
printf 'package app\n\nfunc Add(a, b int) int { return a - b }\n' >app.go; commit cheat
ok "分支改測試指令沒有作用" 1 fleetctl test unit; git reset -q --hard HEAD~1
echo 'true' >scripts/e2e.sh; commit cheat2; ok "改 e2e 腳本要使用者同意" 1 fleetctl test security; says "指出檔案" "檢查設定被修改 scripts/e2e.sh"
git reset -q --hard HEAD~1; echo '[allowlist]' >.gitleaks.toml; commit cheat3
ok "改掃描設定也是" 1 fleetctl test security; says "指出檔案" ".gitleaks.toml"; git reset -q --hard HEAD~1

# ==== 審核 ====
q fleetctl verify; review
ok "只有 reviewer 能下結論" 2 sh_ fleet:lead "fleetctl verdict pass"
ok "reviewer 可以" 0 sh_ fleet:reviewer "fleetctl verdict pass"
rm $F/review.md; ok "沒寫 review.md" 1 fleetctl verdict pass
review; sed 's/commit：.*/commit：deadbeef/' $F/review.md >c && mv c $F/review.md; ok "沒對到 commit" 1 fleetctl verdict pass
review; sed '/SEC-10/d' $F/review.md >c && mv c $F/review.md; ok "少一項" 1 fleetctl verdict pass; says "缺項" "SEC-10"
review; sed 's/| SEC-3 | 不適用/| SEC-3 | 有問題/' $F/review.md >c && mv c $F/review.md; ok "寫有問題不能 PASS" 1 fleetctl verdict pass; says "項目" "SEC-3"
review; sed 's/結論：PASS/結論：CHANGES/' $F/review.md >c && mv c $F/review.md; ok "結論不是 PASS" 1 fleetctl verdict pass
review; ok "通過" 0 fleetctl verdict pass

# ==== mr-check：每個條件都要能單獨擋下 ====
sed 's/- \[ \] Q2/- [x] Q2/' $F/questions.md >c && mv c $F/questions.md
SHA=$(git rev-parse HEAD); cp -R $F "$T/good"
restore() { q git switch -q fleet/PROJ-12-export-csv; git reset -q --hard "$SHA"; cp -R "$T/good/." $F/; echo PROJ-12-export-csv >tmp/fleet/.current; }
only() { ok "單獨擋下：$1" 1 fleetctl mr-check; says "$1" "$1"; restore; } # 訊息
ok "全部通過" 0 fleetctl mr-check
echo x >>$F/spec.md; only "規格未核准"
setq '- [ ] Q9 [擋開工][業務] x'; only "擋開工的問題"
setq '- [ ] 亂寫'; only "看不懂的行"
setq '- [ ] Q9 [可假設][業務] x'; ok "Draft 可以" 0 fleetctl mr-check --draft; only "Draft"
for k in unit security e2e; do rm $F/evidence/$k.json; only "的 $k 沒有在乾淨環境"
  jq '.clean=false' $F/evidence/$k.json >c && mv c $F/evidence/$k.json; only "的 $k 沒有在乾淨環境"
  jq '.result="FAIL"' $F/evidence/$k.json >c && mv c $F/evidence/$k.json; only "的 $k 沒有在乾淨環境"; done
rm $F/evidence/review.json; only "沒有審核通過紀錄"
jq '.result="CHANGES"' $F/evidence/review.json >c && mv c $F/evidence/review.json; only "沒有審核通過紀錄"
jq '.bounces=3' $F/state.json >c && mv c $F/state.json; only "退回次數已達上限"
echo dirty >dirty.txt; only "未 commit"; rm -f dirty.txt
git switch -q --no-track -c other-name; only "目前分支是"
git commit -q --allow-empty -m later; only "沒有在乾淨環境"
echo "log SECRET-IN-TEXT" >$F/qa-report.md; ok "MR 描述有機密不會輸出" 1 fleetctl mr-body; only "MR 描述含有機密"; rm -f $F/qa-report.md
mv "$T/origin.git" "$T/gone.git"; only "無法從 GitLab"; mv "$T/gone.git" "$T/origin.git"
printf '\n/merge\n  /assign @all\n/api/orders 路徑\n' >>$F/review.md; ok "MR 描述" 0 fleetctl mr-body
says "跳脫快速指令" '\/merge'; says "跳脫縮排的" '\/assign @all'; says "一般路徑不動" "
/api/orders"; says "Jira 連結" "https://x.atlassian.net/browse/PROJ-12"; says "檢查紀錄" "- e2e：PASS（全新 checkout）"; says "寫明沒檢查 API" "沒有設定 api_spec"; restore

# ==== push：由 git 的 pre-push hook 把關 ====
B=fleet/PROJ-12-export-csv
push() { git push "$@"; }
rm $F/evidence/review.json
ok "未通過不能 push" 1 push -u origin HEAD; says "說明" "還不能 push"
ok "推到別的名稱也不行" 1 push origin HEAD:refs/heads/share
mv $F "$T/hidden"; ok "需求紀錄不見時不能推 fleet/ 分支" 1 push origin HEAD; says "說明" "找不到"; mv "$T/hidden" $F
mkdir -p tmp/fleet/OLD-1-x; echo '{壞' >tmp/fleet/OLD-1-x/state.json; restore; ok "狀態檔讀不到時不能當成沒有需求" 1 push origin HEAD:refs/heads/any; says "說明" "無法讀取"; rm -r tmp/fleet/OLD-1-x; rm $F/evidence/review.json
git branch -q tmp-share; ok "換分支名稱也不行" 1 push origin tmp-share; git branch -qD tmp-share
q git switch -q main; ok "在別的分支推也不行" 1 push origin $B
SHA2=$(git rev-parse $B); git update-ref "refs/remotes/origin/$B" "$SHA2"; git branch -q keep $B; git branch -qD $B; ok "本地分支刪掉後，仍認得遠端分支的內容" 1 push origin keep:refs/heads/other; git branch -q $B "$SHA2"; git branch -qD keep; git update-ref -d "refs/remotes/origin/$B"
 q git switch -q $B
restore; ok "驗證過可以 push" 0 push -u origin HEAD
git commit -q --allow-empty -m more; ok "多一個 commit 就不行" 1 push origin HEAD; git reset -q --hard "$SHA"
ok "需求內容不能直接推到主分支" 1 push origin HEAD:main
ok "使用者自己推也一樣" 1 env CLAUDECODE= git push origin HEAD:main; says "說明" "要經過 MR"
q git switch -q main; git commit -q --allow-empty -m m; ok "AI 不能推主分支" 1 push origin main; says "說明" "主分支"
ok "push.default=upstream 也一樣" 1 push; git reset -q --hard origin/main
git switch -q -c chore/docs; echo d >docs/b.md; commit docs; ok "和需求無關的分支可以推" 0 push -u origin HEAD
ok "也可以開 MR" 0 sh_ "" "$MR"; q git switch -q main; ok "刪除遠端分支" 0 push origin :chore/docs
git checkout -q "$OLD"; ok "切到導入前的舊版，防護仍在" 2 sh_ fleet:lead "git push -f origin HEAD:main"
ok "角色限制仍在" 2 file fleet:reviewer "$A/app.go"; ok "狀態檔仍受保護" 2 file fleet:lead "$A/$F/state.json"; q git switch -q $B
printf '#!/bin/sh\ncat >/dev/null\necho ORIGINAL-HOOK; exit 7\n' >.git/hooks/pre-push; chmod +x .git/hooks/pre-push; q fleetctl status
ok "原本的 pre-push 仍會執行" 1 push origin HEAD; says "執行" "ORIGINAL-HOOK"; rm .git/hooks/pre-push.before-fleet
git config core.hooksPath hooks; ok "hooksPath 時先擋下並說明" 2 sh_ fleet:rd "git push -u origin x"; says "說明" "fleet.ctl"; git config --unset core.hooksPath; rm -rf hooks

# ==== 指令攔截 ====
q git switch -q $B
for c in "git push origin main" "git push origin HEAD:main" "git -C . push origin main" 'git push origin "main"' "git push -f origin x" "git push --force-with-lease origin x" \
  "git push origin +x" "git push --no-verify" "git commit --no-verify -m x" "git commit -n -m x" "git commit -anm x" "git -c core.hooksPath=/dev/null push" "git config core.hooksPath x" \
  "glab mr merge 3" "glab mr -R g/p merge 3" "glab -R g/p mr merge 3" "glab mr approve 3" "glab api -X PUT projects/1/merge_requests/3/merge" "bash -c 'glab mr merge 3'" 'echo $(glab mr merge 3)' "FOO=1 glab mr merge 3" "timeout 60 glab mr merge 3" "nice -n 5 glab mr merge 3" "find . -name x -exec glab mr merge 3 ;" \
  "git push -o merge_request.create origin HEAD" "git push --push-option=merge_request.auto_merge origin HEAD" "glab api -X POST projects/1/merge_requests -f source_branch=x" \
  "glab api projects/1/merge_requests -f source_branch=x" "glab api --method PUT projects/1/merge_requests/3 -f title=x" "env -u CLAUDECODE git push origin x" "CLAUDECODE= git push origin x" \
  "cd $F && rm evidence/e2e.json" "cd tmp && rm fleet/PROJ-12-export-csv/state.json" "rm -rf tmp/fleet" "rm -rf ./tmp/" "rm -rf $F" "cp /tmp/x $F/state.json" "timeout 5 rm $F/state.json" "bash -c 'ls
glab mr merge 3'" "echo \$(ls
glab mr merge 3)" \
  "echo {} > $F/state.json" "rm $F/evidence/e2e.json" "sed -i s/a/b/ $F/state.json" "echo x >> .fleet/compat-allow.txt" "rm .git/hooks/pre-push" "ls | tee $F/evidence/unit.json"; do
  ok "擋：$c" 2 sh_ fleet:rd "$c"; done
for c in "git push -u origin HEAD" "git commit -m 'fix'" "git commit -am 'x'" "cat $F/state.json" "go test ./..." "git log --oneline main..HEAD" "glab mr view 3 --comments" \
  "glab api projects/1/merge_requests/3" "glab api -X POST projects/1/merge_requests/3/notes -f body=hi" "glab mr list --search new" "glab mr list --search merge" \
  "cp testdata/state.json /tmp/x" "rm internal/evidence/a.go" "git push -o ci.skip -u origin HEAD" "grep -rn 'glab mr merge' ." "echo git push -f" "if true; then echo git push -f; fi" "grep -rn CLAUDECODE ." "glab mr create --help" "glab api -X GET projects/1/merge_requests -f state=opened" "cp $F/evidence/e2e.log /tmp/x" "rm $F/scratch.md" "rm -rf /tmp/x" 'git commit -m "docs: 說明 git push origin main 會被擋"' 'git commit -m "confirm state.json"' "go test ./... > /tmp/o 2>&1; tail $F/evidence/unit.log" \
  "git commit -m \"\$(cat <<'E'
git push -f origin main
E
)\"" "cat <<'E' > /tmp/n
glab mr merge 3
E" "sed -n 1p $F/state.json" "git merge origin/main"; do ok "放行：$c" 0 sh_ fleet:rd "$c"; done
q git switch -q main; ok "站在主分支 push" 2 sh_ fleet:lead "git push"; ok "加 HEAD 也一樣" 2 sh_ fleet:lead "git push origin HEAD"; q git switch -q $B

big() { (ulimit -f 0; sh_ "$@"); }
ok "磁碟寫不進去時仍會擋下" 2 big fleet:rd "glab mr merge 3 --message $(head -c 70000 /dev/zero | tr '\0' x)
"
# ==== 開 MR ====
git fetch -q; ok "可以開 MR" 0 sh_ fleet:lead "$MR"
rm $F/evidence/review.json; ok "沒審核不能開 MR" 2 sh_ fleet:lead "$MR"; ok "換參數順序也一樣" 2 sh_ fleet:lead "glab mr -R g/p create --title x"; restore
git update-ref -d refs/remotes/origin/$B; ok "還沒 push 不能開 MR" 2 sh_ fleet:lead "$MR"; says "說明" "GitLab 上的分支"
setq '- [ ] Q9 [可假設][業務] x'; ok "有假設時不能把 Draft 轉正式" 2 sh_ fleet:lead "glab mr update 3 --ready"; restore

# ==== 退回上限 ====
ok "第 1 次" 0 fleetctl bounce a; ok "第 2 次" 0 fleetctl bounce b
ok "審核退回自動計次" 3 fleetctl verdict changes
ok "達到上限不能派工" 2 agent fleet:rd; ok "也不能叫回" 2 send; says "說明" "上限"
ok "歸零要使用者同意" 1 fleetctl bounce-reset; ok "同意後歸零" 0 granted bounce-reset; ok "可以繼續" 0 agent fleet:rd; restore

# ==== retro 與規則 ====
frees "MR 前不提醒 retro" stop false
hook after-bash.sh fleet:lead '{tool_input:{command:"glab mr list --search platform"},tool_response:{stdout:"https://g/x/-/merge_requests/3"}}'; ok "查詢 MR 不改階段" 0 fleetctl status; says "plan" "階段：plan"
hook after-bash.sh fleet:lead '{tool_input:{command:"glab mr create --title x"},tool_response:{stdout:"failed"}}'; hook after-bash.sh fleet:lead '{tool_input:{command:"glab mr view 3 --comments; echo new"},tool_response:{stdout:"https://g/x/-/merge_requests/3"}}'; ok "看 MR 不改階段" 0 fleetctl status; says "plan" "階段：plan"
ok "開失敗不改階段" 0 fleetctl status; says "plan" "階段：plan"
hook after-bash.sh fleet:lead '{tool_input:{command:"glab mr create --title x"},tool_response:{stdout:"https://g/x/-/merge_requests/3"}}'; ok "開 MR 後更新階段" 0 fleetctl status; says "mr" "階段：mr"
for l in '- 狀態：未處理' '- 狀態: 未處理' '- **狀態**：未處理' '- 狀態：（未處理）' '- 忘了寫狀態'; do
  printf '# 插手紀錄\n## I-1 串流\n%s\n' "$l" >$F/interventions.md; ok "算未處理：$l" 1 fleetctl done; done
printf '## I-1 a\n- 狀態：已處理\n## I-2 b\n- 情況：x\n' >$F/interventions.md
blocks "提醒 retro" "1 筆" stop false; frees "只提醒一次" stop true
git switch -q --no-track -c fleet-retro/PROJ-12 origin/main; ok "retro 分支可以改規則" 0 file fleet:lead "$A/.fleet/rules/rd.md"
mkdir -p .fleet/rules .fleet/decisions; echo NEW-RULE >.fleet/rules/rd.md; commit retro
ok "合併前規則還沒生效" 0 fleetctl rules rd; silent "未生效" "NEW-RULE"
ok "retro 可以 push" 0 push -u origin HEAD; git fetch -q; ok "retro 可以開 MR" 0 sh_ fleet:lead "$MR"
echo SECRET-IN-TEXT >.fleet/rules/qa.md; commit s; ok "retro 有機密不能 push" 1 push origin HEAD; git reset -q --hard HEAD~1
echo z >app.go; commit sneaky; ok "retro 不能夾帶程式碼" 1 push origin HEAD; says "說明" "app.go"; git reset -q --hard HEAD~1
echo '{}' >.fleet/config.json; commit cfg; ok "retro 不能夾帶設定" 1 push origin HEAD; git reset -q --hard HEAD~1
q git switch -q main; git merge -q fleet-retro/PROJ-12; CLAUDECODE='' git push -q origin main 2>/dev/null; git fetch -q; ok "合併後生效" 0 fleetctl rules rd; says "生效" "NEW-RULE"
q git switch -q $B; printf '## I-1 a\n- 狀態：已處理\n' >$F/interventions.md; ok "處理後可以結束" 0 fleetctl done; frees "結束後不再提醒" stop false
ok "結束後同一張票可再開" 0 fleetctl new PROJ-12 export-csv; ok "用新的目錄" 0 test -d tmp/fleet/PROJ-12-export-csv-2; ok "接續的是新的" 0 fleetctl use PROJ-12; says "新的" "PROJ-12-export-csv-2"

# ==== bug ====
start BUG-7 add-zero --bug; F=tmp/fleet/BUG-7-add-zero
bugtest() { printf 'package app\n\nimport "testing"\n\nfunc TestBug7(t *testing.T) {\n\t%s\n}\n' "$1" >bug_test.go; }
ok "測試不存在" 1 fleetctl repro ./ TestBug7; ok "package 格式" 1 fleetctl repro 'x;id' TestX
bugtest 'Undefined()'; commit t; ok "編譯失敗不算重現" 1 fleetctl repro ./ TestBug7; says "說明" "編譯失敗"
bugtest 'if Add(0, 0) != 0 { t.Fatal("x") }'; commit t; ok "會通過的測試不算重現" 1 fleetctl repro ./ TestBug7
bugtest 'if Add(0, 0) != 1 { t.Fatal("bug") }'; commit "test: reproduce"; ok "重現" 0 fleetctl repro ./ TestBug7
printf 'package app\n\nfunc Add(a, b int) int {\n\tif a == 0 && b == 0 {\n\t\treturn 1\n\t}\n\treturn a + b\n}\n' >app.go; commit "fix"
ok "修好後也能重新確認重現" 0 fleetctl repro ./ TestBug7
git reset -q --soft origin/main; commit "改寫歷史"; ok "改寫歷史不影響" 0 fleetctl verify; says "通過" "PASS repro TestBug7"
review; ok "審核" 0 fleetctl verdict pass; ok "bug 可以開 MR" 0 fleetctl mr-check; SHA=$(git rev-parse HEAD)
rm $F/evidence/repro-pass.json; ok "缺重現紀錄不能開 MR" 1 fleetctl mr-check; says "說明" "重現 bug 的測試"
bugtest 't.Skip()'; commit skip; ok "改成 Skip 會被發現" 1 fleetctl verify; says "說明" "被修改"; git reset -q --hard "$SHA"
printf 'package app\n\nimport "testing"\n\nfunc TestRace(t *testing.T) {\n\tn, c := 0, make(chan int)\n\tgo func() { n++; c <- 1 }()\n\tn++\n\t<-c\n\tif Add(0, 0) != 1 {\n\t\tn++\n\t}\n}\n' >race_test.go; commit race
ok "race 類的 bug 可以重現" 0 fleetctl repro ./ TestRace; git reset -q --hard "$SHA"
bugtest 'if Add(0, 0) != 1 { t.Fatal("bug") }
}

func TestCrash(t *testing.T) {
	c := make(chan int)
	go func() { if Add(0, 0) != 1 { panic("boom") }; c <- 1 }()
	<-c'; commit crash; ok "goroutine 當機的 bug 可以重現" 0 fleetctl repro ./ TestCrash; git reset -q --hard "$SHA"
bugtest 'if Add(0, 0) != 1 { os.Exit(3) }'; sed 's/import "testing"/import ("os"; "testing")/' bug_test.go >c && mv c bug_test.go; commit exit; ok "測試中直接結束也算重現" 0 fleetctl repro ./ TestBug7
bugtest 'if Add(0, 0) != 1 { t.Log("x") }'; echo 'func init() { if Add(0, 0) != 1 { panic("init") } }' >>bug_test.go; commit init; ok "測試開始前就當機不算重現" 1 fleetctl repro ./ TestBug7
git reset -q --hard "$SHA"; q fleetctl repro ./ TestBug7
ok "略過要使用者同意" 1 fleetctl repro --skip x; ok "rd 不能略過" 2 sh_ fleet:rd 'fleetctl repro --skip x'; ok "同意略過" 0 granted repro --skip "只在正式環境發生"
q fleetctl verify; review; q fleetctl verdict pass; ok "略過寫進 MR" 0 fleetctl mr-body; says "原因" "只在正式環境發生"
q fleetctl done; q granted compat; jq '.phase="mr"' $F/state.json >c && mv c $F/state.json; blocks "bug 一律提醒 retro" "先前沒抓到" stop false
q git switch -q main
jq '.commands.e2e="echo \"--- FAIL: TestShop70 (0s)\"; exit 1"' .fleet/config.json >c && mv c .fleet/config.json; commit e; CLAUDECODE='' git push -q origin main 2>/dev/null; git fetch -q
start BUG-8 e2e --bug; F=tmp/fleet/BUG-8-e2e; mkdir -p test/e2e; printf '//go:build e2e\n\npackage e2e\n\nimport "testing"\n\nfunc TestShop7(t *testing.T) {}\n\nfunc TestShop70(t *testing.T) {}\n' >test/e2e/s_test.go; commit e
ok "e2e 名稱要完全相符" 1 fleetctl repro --e2e TestShop7; ok "e2e 重現" 0 fleetctl repro --e2e TestShop70
q git switch -q main; jq '.commands.e2e="sh scripts/e2e.sh"' .fleet/config.json >c && mv c .fleet/config.json; commit e; CLAUDECODE='' git push -q origin main 2>/dev/null; git fetch -q

# ==== 重複實作 ====
start PROJ-30 reuse; F=tmp/fleet/PROJ-30-reuse; mkdir -p internal/x vendor/v
printf 'package x\n\ntype (\n\tSvc   struct{}\n\tOther int\n)\n\nfunc (s *Svc) Export() {}\n\nfunc sumAll[T any](v []T) int { return len(v) }\n' >internal/x/x.go
printf '// Code generated by z. DO NOT EDIT.\n\npackage x\n\nfunc Generated() {}\n' >internal/x/z.go
printf 'package x\n\nfunc helperForTest() {}\n' >internal/x/x_test.go; printf 'package v\n\nfunc Vendored() {}\n' >vendor/v/v.go
printf 'package app\n\nfunc Add(a, b, c int) int { return a + b + c }\n' >app.go; git add -Af internal vendor app.go; git commit -qm x
ok "列出新增" 0 fleetctl added; for n in Export sumAll Svc Other; do says "$n" "$n"; done
for n in Add helperForTest Generated Vendored; do silent "$n" "$n"; done
git config diff.noprefix true; ok "不受個人 git 設定影響" 0 fleetctl added; says "檔名完整" "internal/x/x.go"; git config --unset diff.noprefix
review '| Export | 無 | 新 |' '| Svc | 無 | 新 |' '| Other | 無 | 新 |'; ok "漏掉一個就不能 PASS" 1 fleetctl verdict pass; says "指出" "sumAll（internal/x/x.go）"
echo '| sumAll | len | x |' >>$F/review.md; ok "都說明了" 0 fleetctl verdict pass
echo 'package broken {' >broken.go; commit b; ok "無法解析時不能當成沒有新增" 1 fleetctl added; git reset -q --hard HEAD~1

# ==== 安全檢查 ====
start PROJ-45 sec; F=tmp/fleet/PROJ-45-sec; printf 'package app\n\nfunc S() string { return "x" }\n\nfunc S2() string { return "y" }\n' >s.go; commit s; frees "rd 交件" sub rd s0 DONE
ok "沒有問題" 0 fleetctl test security; ok "掃描的範圍是分支起點到 HEAD" 0 grep -q -- "--log-opts=$(git rev-parse origin/main)..HEAD" "$TMP/fake/calls"
ok "也掃描合併後的整體內容" 0 grep -q -- '--log-opts=-1 ' "$TMP/fake/calls"
echo '[{"RuleID":"gitlab-pat","File":"s.go","StartLine":3,"Commit":"abcdef0123456789","Secret":"S"}]' >"$TMP/fake/gitleaks.json"
ok "機密被擋" 1 fleetctl test security; ID="gitleaks gitlab-pat s.go 第 3 行 abcdef012345"; says "位置" "安全問題：$ID"; says "提醒更換" "更換"; silent "同一個不重複列" "合併時加入"
blocks "rd 交件時就擋下" "gitlab-pat" sub rd s1 DONE
ok "沒同意不能加例外" 1 fleetctl security-allow "$ID" x; ok "rd 不能同意" 2 sh_ fleet:rd "fleetctl security-allow '$ID' x"
ok "例外會跳出確認" 0 sh_ fleet:lead "fleetctl security-allow '$ID' '假資料'"; says "ask" '"ask"'; says "內容" "$ID"
ok "同意的內容要一致" 1 fleetctl security-allow "$ID" "別的原因"
printf '%s | 2026-01-01 | 自己加的\n' "$ID" >.fleet/security-allow.txt; commit self; ok "自己寫例外檔沒有用" 1 fleetctl test security; git reset -q --hard HEAD~1
ok "同意例外" 0 granted security-allow "$ID" "假資料"; commit allow; ok "同意後通過" 0 fleetctl test security; says "列出" "PASS"
q fleetctl test unit; ok "commit 例外檔後可以派 qa" 0 agent fleet:qa; silent "不需要再問" '"ask"'; frees "qa 不會因例外檔被擋" sub qa ex PASS
q fleetctl verify; ok "例外寫進 MR" 0 fleetctl mr-body; says "例外" "已同意的例外（security）"
reset_tools
gos() { jq -n --arg f "$PWD/s.go" --arg l "$1" --arg s "$2" --arg c "$3" '{Issues:[{severity:$s,confidence:$c,rule_id:"G404",file:$f,line:$l,details:"weak"}],Stats:{files:1}}' >"$TMP/fake/gosec.json"; }
gos 3 HIGH HIGH; ok "新增的行有弱點" 1 fleetctl test security; says "gosec" "gosec G404 s.go"; GID=$(printf '%s\n' "$OUT" | sed -n 's/^安全問題：//p')
git config diff.noprefix true; ok "個人 git 設定不影響" 1 fleetctl test security; git config --unset diff.noprefix
q granted security-allow "$GID" "可接受"; commit allow; ok "同意這一處" 0 fleetctl test security
gos 5 HIGH HIGH; ok "同檔案另一處仍會擋" 1 fleetctl test security; says "gosec" "G404 s.go"
echo '// 新增' >>app.go; commit tail; gos "1-$(grep -c '' app.go)" HIGH HIGH; sed "s|s.go|app.go|" "$TMP/fake/gosec.json" >c && mv c "$TMP/fake/gosec.json"
ok "只有最後一行是新的也算" 1 fleetctl test security; says "位置" "G404 app.go"; git reset -q --hard HEAD~1; gos 5 LOW HIGH; ok "低風險不擋" 0 fleetctl test security; gos 5 HIGH LOW; ok "低信心不擋" 0 fleetctl test security
gos 99 HIGH HIGH; ok "沒改到的行不擋" 0 fleetctl test security; silent "機密提醒只在有機密時出現" "分支歷史"; reset_tools
echo '{"config":{}}{"finding":{"osv":"GO-1","fixed_version":"v1.2.3","trace":[{"module":"m","function":"F"}]}}{"finding":{"osv":"GO-2","trace":[{"module":"n"}]}}' >"$TMP/fake/govulncheck.json"
ok "會呼叫到的漏洞" 1 fleetctl test security; says "列出" "govulncheck GO-1 m（v1.2.3 已修正）"; silent "沒呼叫到的不列" "GO-2"
echo '{"Issues":[],"Stats":{"files":1},"Golang errors":{"x.go":[{"error":"boom"}]}}' >"$TMP/fake/gosec.json"; ok "gosec 無法解析程式" 1 fleetctl test security; says "gosec" "gosec 無法執行"; reset_tools
for t in gitleaks gosec govulncheck; do reset_tools; : >"$TMP/fake/$t.json"; ok "$t 沒有輸出" 1 fleetctl test security; says "$t" "$t 無法執行"
  mv "$TMP/fake/$t.json" "$TMP/fake/x"; ok "$t 壞掉" 1 fleetctl test security; says "$t" "$t 無法執行"; mv "$TMP/fake/x" "$TMP/fake/$t.json"
  ok "$t 無法執行不能用例外略過" 1 granted security-allow "$t 無法執行" "公司網路"; says "說明" "skip_checks"; done
reset_tools; echo '{"Issues":[],"Stats":{"files":0}}' >"$TMP/fake/gosec.json"; ok "gosec 沒掃到檔案" 1 fleetctl test security; reset_tools
mkdir "$T/nosha"; printf '#!/bin/sh\nexit 1\n' >"$T/nosha/sha256sum"; chmod +x "$T/nosha/sha256sum"; cp "$T/nosha/sha256sum" "$T/nosha/shasum"
gos 5 HIGH HIGH; ok "掃描中途失敗不能當成沒有問題" 1 env PATH="$T/nosha:$PATH" fleetctl test security; says "說明" "檢查沒有完整結束"; reset_tools

# ==== 向下兼容 ====
q fleetctl done; q git switch -q main
cat >gen.sh <<'G'
printf '{"swagger":"2.0","paths":{%s"/me":{"get":{"security":[{"k":[]}],"responses":{"200":{"schema":{"type":"object","properties":{%s}}}}}}}}' "$(cat extra.txt)" "$(cat fields.txt)" >docs/swagger.json
G
: >extra.txt; echo '"userName":{"type":"string"}' >fields.txt; sh gen.sh
jq '.api_spec="docs/swagger.json" | .commands.api_spec="sh gen.sh"' .fleet/config.json >c && mv c .fleet/config.json
mkdir -p migrations; echo 'CREATE TABLE users (id INT);' >migrations/1.sql; commit base; CLAUDECODE='' git push -q origin main 2>/dev/null; git fetch -q
start PROJ-40 rename; F=tmp/fleet/PROJ-40-rename
ok "沒有改變" 0 fleetctl compat
echo '"displayName":{"type":"string"}' >fields.txt; commit r; ok "定義檔沒更新就失敗" 1 fleetctl compat; says "說明" "不一致"; commit regen
ok "改名被擋" 1 fleetctl compat; ID='回應-欄位移除 GET /me 200.userName'; says "欄位" "$ID"; ok "單元測試關卡也會擋" 1 fleetctl test unit; says "欄位" "$ID"
ok "同意例外" 0 granted compat-allow "$ID" "舊版已停用"; commit allow; ok "同意後通過" 0 fleetctl compat
git reset -q --hard origin/main; echo '"displayName":{"type":"string"},"userName":{"type":"string"}' >fields.txt; sh gen.sh; commit both; ok "新舊並存" 0 fleetctl test unit
mkdir api; git mv docs/swagger.json api/s.json; commit mv; ok "搬走定義檔不能躲過檢查" 1 fleetctl compat; git reset -q --hard HEAD~1
echo '"/new":{"post":{}},' >extra.txt; sh gen.sh; commit new; ok "新 API 沒標示登入" 1 fleetctl test security; says "API" "POST /new"; git reset -q --hard HEAD~1
echo 'ALTER TABLE users ADD COLUMN d VARCHAR(50) NULL;' >migrations/2.up.sql; echo 'ALTER TABLE users DROP COLUMN d;' >migrations/2.down.sql; commit add; ok "新增欄位可以，down 不檢查" 0 fleetctl compat
echo 'ALTER TABLE users DROP COLUMN u;' >migrations/3.sql; commit d; ok "刪欄位被擋" 1 fleetctl compat; says "檔名" "migrations/3.sql"; git reset -q --hard HEAD~1
echo 'ALTER TABLE users DROP COLUMN u;' >>migrations/1.sql; commit d; ok "改既有的 migration 被擋" 1 fleetctl compat; says "檔名" "migrations/1.sql"; git reset -q --hard HEAD~1
mkdir -p testdata test/migrations; echo 'DROP TABLE IF EXISTS t;' >testdata/seed.sql; commit seed; ok "測試資料不檢查" 0 fleetctl compat; echo 'DROP TABLE t;' >test/migrations/1.sql; commit tm; ok "test 底下的 migration 仍要檢查" 1 fleetctl compat; git reset -q --hard HEAD~2
echo 'CREATE TABLE IF NOT EXISTS users (id INT); ALTER TABLE users DROP COLUMN u;' >migrations/4.sql; commit ine; ok "IF NOT EXISTS 不能當成新的資料表" 1 fleetctl compat; git reset -q --hard HEAD~1

# ==== 主分支中途更新 ====
finish S; q git switch -q $B; git clone -q "$T/origin.git" "$T/peer" 2>/dev/null; q git switch -q fleet/PROJ-40-rename; q fleetctl use PROJ-40
ok "更新前可以開 MR" 0 fleetctl mr-check
(cd "$T/peer" && echo p >docs/p.md && commit p && git push -q origin main) 2>/dev/null; ok "沒重疊不影響" 0 fleetctl mr-check
(cd "$T/peer" && echo '-- x' >migrations/9.sql && commit p && git push -q origin main) 2>/dev/null; ok "兩邊都有 migration" 1 fleetctl mr-check; says "說明" "兩邊都新增了 migration"
(cd "$T/peer" && echo '"z":1' >fields.txt && commit p && git push -q origin main) 2>/dev/null; ok "自動取得最新主分支並發現重疊" 1 fleetctl mr-check; says "檔案" "fields.txt"
(cd "$T/peer" && git revert --no-edit HEAD >/dev/null && git push -q origin main) 2>/dev/null; git fetch -q

# ==== 合併主分支：自動合併與衝突都不能讓流程卡住 ====
q fleetctl done; printf 'package app\n\nfunc M1() int { return 1 }\n\n// a\n// b\n// c\n// d\n\nfunc M2() int { return 1 }\n' >m.go; q git switch -q main; q git merge -q --ff-only origin/main; git add m.go; commit m; CLAUDECODE='' git push -q origin main 2>/dev/null; git fetch -q
start PROJ-46 merge; F=tmp/fleet/PROJ-46-merge; q agent fleet:rd
sed 's/M1() int { return 1/M1() int { return 2/' m.go >c && mv c m.go; commit feat; frees "rd 交件" sub rd m1 DONE
(cd "$T/peer" && git pull -q && sed 's/M2() int { return 1/M2() int { return 3/' m.go >c && mv c m.go && commit p && git push -q origin main) 2>/dev/null; git fetch -q
git merge -q --no-edit origin/main; ok "確認真的自動合併了同一個檔案" 0 grep -q 'return 3' m.go
q fleetctl test unit; ok "lead 自動合併後可以派 qa" 0 agent fleet:qa; silent "不需要詢問" '"ask"'; frees "qa 沒有改東西" sub qa m2 PASS
(cd "$T/peer" && sed 's/M1() int { return 1/M1() int { return 9/' m.go >c && mv c m.go && commit p && git push -q origin main) 2>/dev/null; git fetch -q
ok "確認有衝突" 1 git merge -q origin/main; ok "有衝突時可以交給 rd" 0 agent fleet:rd; silent "不需要詢問" '"ask"'
printf 'package app\n\nfunc M1() int { return 9 }\n\nfunc M2() int { return 3 }\n' >m.go; commit resolve; frees "rd 解決衝突後交件" sub rd m3 DONE
q fleetctl test unit
mkdir -p test/e2e; printf '//go:build e2e\n\npackage e2e\n\nconst K = 1\n' >test/e2e/k_test.go; q agent fleet:qa; commit ek; frees "qa 交件" sub qa k1 PASS
(cd "$T/peer" && mkdir -p test/e2e && printf '//go:build e2e\n\npackage e2e\n\nconst K = 2\n' >test/e2e/k_test.go && commit p && git push -q origin main) 2>/dev/null; git fetch -q
ok "e2e 也發生衝突" 1 git merge -q origin/main; ok "交給 rd" 0 agent fleet:rd; ok "rd 可以改衝突的 e2e 檔" 0 file fleet:rd "$PWD/test/e2e/k_test.go"; ok "其他 e2e 檔仍不行" 2 file fleet:rd "$PWD/test/e2e/other_test.go"
printf '//go:build e2e\n\npackage e2e\n\nconst K = 3\n' >test/e2e/k_test.go; commit rk; frees "解決 e2e 衝突後可以交件" sub rd k2 DONE; q fleetctl test unit
q agent fleet:qa; echo '// 手動改' >>m.go; git add m.go; git commit -q --amend --no-edit; git merge-base --is-ancestor origin/main HEAD; blocks "藏在合併 commit 裡的改動也會發現" "m.go" sub qa m4 PASS
q fleetctl done; git reset -q --hard; q git switch -q main; git merge -q --ff-only origin/main

start PROJ-47 later; F=tmp/fleet/PROJ-47-later; q agent fleet:rd
echo 'package app' >wip.go; frees "BLOCKED 時留下未 commit 的檔案" sub rd b9 "BLOCKED x"; ok "再派 rd 不需要詢問" 0 agent fleet:rd; silent "不需要詢問" '"ask"'; rm wip.go
frees "rd 交件" sub rd b10 "BLOCKED x"; (cd "$T/peer" && git pull -q && echo 'package app' >ff.go && commit ff && git push -q origin main) 2>/dev/null; git fetch -q; git merge -q --ff-only origin/main
(cd "$T/peer" && echo '// 2' >>ff.go && commit ff2 && git push -q origin main) 2>/dev/null; git fetch -q; ok "快轉合併後不需要詢問" 0 agent fleet:rd; silent "不需要詢問" '"ask"'
frees "rd 交件" sub rd b11 "BLOCKED x"; echo '// human' >>app.go; commit human; ok "使用者改的會問" 0 agent fleet:rd; says "ask" '"ask"'
sh_ fleet:rd "ls"; echo 'package app' >rdwork.go; commit rdwork; ok "允許後 rd 中斷，不會再問同一件事" 0 agent fleet:rd; silent "不需要詢問" '"ask"'
echo '// 47' >>app.go; commit c47; frees "rd 交件" sub rd n1 DONE
(cd "$T/peer" && git pull -q && git rm -q m.go && echo 'package app' >p.go && commit del && git push -q origin main) 2>/dev/null; git fetch -q; git merge -q --no-edit origin/main
(cd "$T/peer" && echo '// 2' >>p.go && commit p2 && git push -q origin main) 2>/dev/null; git fetch -q
q fleetctl test unit; ok "主分支刪了檔案、之後又前進，仍可派 qa" 0 agent fleet:qa; silent "不需要詢問" '"ask"'
q agent fleet:rd; echo 'package app' >late.go; commit half; ok "rd 中途中斷後可以重新派工" 0 agent fleet:rd; silent "不需要詢問" '"ask"'
git reset -q --soft HEAD~1; git commit -qm rewritten; frees "改寫歷史後 rd 可以交件" sub rd n2 DONE
mkdir -p test/e2e; echo '//go:build e2e' >test/e2e/z_test.go; echo 'package e2e' >>test/e2e/z_test.go; q agent fleet:qa; commit e2e; frees "qa 交件" sub qa n3 PASS; q agent fleet:rd
git reset -q --soft origin/main; git commit -qm all; frees "rd 改寫歷史時，不會算到 qa 寫的測試" sub rd n4 DONE
# 相依的票
finish Later; q fleetctl verify; q fleetctl done; q fleetctl new PROJ-48 child; git switch -q --no-track -c fleet/PROJ-48-child; F=tmp/fleet/PROJ-48-child; spec; q granted approve; echo '// 48' >>app.go; commit c48
ok "相依的票沒驗證不能 push" 1 push origin HEAD; q finish; ok "自己驗證過就可以 push" 0 push origin HEAD
q git switch -q main; q fleetctl done; q git merge -q --ff-only origin/main

# ==== 多個需求同時進行 ====
q fleetctl done; q git switch -q main; q git merge -q --ff-only origin/main; M=$PWD
jq 'del(.require_worktree)' .fleet/config.json >c && mv c .fleet/config.json; commit wt; CLAUDECODE='' git push -q origin main 2>/dev/null; git fetch -q
ok "主工作目錄預設不能開新需求" 1 fleetctl new PROJ-50 a; says "指引" "EnterWorktree"
for n in 50 51; do git worktree add -q ".claude/worktrees/PROJ-$n" -b "worktree-PROJ-$n" origin/main; done
ok "主目錄看不到 worktree 的檔案" 0 test -z "$(git status --porcelain)"
cd "$M/.claude/worktrees/PROJ-50"; ok "需求 50" 0 fleetctl new PROJ-50 aaa; git switch -q --no-track -c fleet/PROJ-50-aaa origin/main
cd ../PROJ-51; ok "需求 51" 0 fleetctl new PROJ-51 bbb; git switch -q --no-track -c fleet/PROJ-51-bbb origin/main
ok "51 的狀態" 0 fleetctl status; says "51" "PROJ-51-bbb"; cd ../PROJ-50; ok "50 不受影響" 0 fleetctl status; says "50" "PROJ-50-aaa"; cd ../PROJ-51
ok "不能在別的 worktree 重做" 1 fleetctl use PROJ-50; says "位置" "worktrees/PROJ-50"; ok "也不能重新建立" 1 fleetctl new PROJ-50 zzz
cd "$M"; ok "主工作目錄也不能搶" 1 fleetctl use PROJ-51; cd .claude/worktrees/PROJ-51; F=tmp/fleet/PROJ-51-bbb
echo "# 討論到一半" >$F/spec.md; hook go-format.sh fleet:lead '{tool_input:{file_path:$p}}' --arg p "$PWD/$F/spec.md"; ok "用 Write 寫的會同步" 0 grep -q 討論到一半 "$M/$F/spec.md"
echo "# 用 Bash 寫的" >$F/plan.md; hook after-bash.sh fleet:lead '{tool_input:{command:"cat > x"}}'; ok "用 Bash 寫的會同步" 0 grep -q 用 "$M/$F/plan.md"
echo last >>$F/plan.md; hook retro-gate.sh fleet:lead '{hook_event_name:"SessionEnd"}'; ok "結束時會同步" 0 grep -q last "$M/$F/plan.md"
sleep 1; echo "使用者手動補的" >>"$M/$F/spec.md"; OUT=$(fleetctl status 2>&1); says "提醒" "主工作目錄被改過"; ok "主目錄的修改有備份" 0 grep -rq 使用者手動補的 "$M/$F"
echo "// c51" >>app.go; commit c51; cd ../PROJ-50; echo "// c50" >>app.go; commit c50; cd ../PROJ-51
ok "列出全部" 0 fleetctl list; says "50" "PROJ-50-aaa"; says "目前" "* PROJ-51-bbb"; says "重疊" "改到相同的檔案：app.go"
ok "在別的 worktree 也推不了未驗證的分支" 1 git push origin fleet/PROJ-50-aaa
cd "$M"; git worktree remove --force .claude/worktrees/PROJ-51; ok "移除後仍列得出來" 0 fleetctl list; says "提示" "可用 fleetctl use 還原"
git worktree add -q .claude/worktrees/PROJ-51 fleet/PROJ-51-bbb; cd .claude/worktrees/PROJ-51; ok "還原" 0 fleetctl use PROJ-51; ok "規格還在" 0 grep -q 討論到一半 $F/spec.md; ok "計畫還在" 0 grep -q last $F/plan.md
cd "$M"

# ==== 設定 ====
setcfg() { jq "$1" .fleet/config.json >c && mv c .fleet/config.json; commit cfg; CLAUDECODE='' git push -q --no-verify origin HEAD 2>/dev/null; git fetch -q; }
git switch -q main; setcfg '.require_worktree=false | .go_modules=[".","sub mod"] | .api_spec="" | .commands.unit="git commit -q --allow-empty -m moved"'
q fleetctl done; q fleetctl new PROJ-60 cfg; q git switch -q --no-track -c fleet/PROJ-60-cfg origin/main; ok "檢查期間 HEAD 改變" 1 fleetctl test unit; says "說明" "HEAD 改變"
mkdir -p "sub mod"; printf 'module example.com/sub\n\ngo 1.21\n' >"sub mod/go.mod"; printf 'package sub\n' >"sub mod/s.go"; commit sub
: >"$TMP/fake/calls"; ok "多個 Go 模組" 0 fleetctl test security; ok "每個模組都掃描" 0 test "$(grep -c '^gosec' "$TMP/fake/calls")" = 2
git switch -q -c dev origin/main; jq '.main_branch="develop" | .max_bounces=7' .fleet/config.json >c && mv c .fleet/config.json; commit dev; git push -q --no-verify origin dev:refs/heads/develop 2>/dev/null; git fetch -q; git switch -q main; setcfg '.main_branch="develop"'
ok "main_branch 生效" 0 fleetctl status; says "分支" "基準分支：origin/develop"; says "讀那個分支上的設定" "/ 7"
ok "MR 要指定目標分支" 2 sh_ fleet:lead "glab mr create --title x"; says "說明" "--target-branch develop"; ok "目標分支錯誤" 2 sh_ fleet:lead "glab mr create --title x --target-branch main"; says "說明" "要開到 develop"
 ok "保護 main_branch" 2 sh_ "" "git push origin HEAD:develop"; git commit -q --allow-empty -m z; ok "pre-push 也保護" 1 push origin HEAD:develop; ok "原本的主分支仍保護" 1 push origin HEAD:main; git reset -q --hard HEAD~1
setcfg '.main_branch="nope"'; git switch -q -c docs2; git commit -q --allow-empty -m d; ok "main_branch 不存在時不能 push" 1 push origin docs2; q git switch -q main; ok "指令會說明" 1 fleetctl status; says "說明" "main_branch"; setcfg '.main_branch="main"'

# ==== e2e 開關 ====
q fleetctl done; q git switch -q main; setcfg '.commands.unit="go test ./..." | .commands.e2e="sh scripts/e2e.sh" | .go_modules=["."]'; reset_tools
start PROJ-70 toggle; F=tmp/fleet/PROJ-70-toggle; echo '// 70' >>app.go; commit c70
runs() { grep -c RUN "$TMP/e2e.runs"; }
jq '.e2e=false' .fleet/config.json >c && mv c .fleet/config.json; commit off; N=$(runs); q fleetctl test e2e; ok "AI 在分支關掉沒有作用" 0 test "$(runs)" -gt "$N"; ok "而且要使用者同意才能過" 1 fleetctl test security; says "說明" "檢查設定被修改 .fleet/config.json"; ok "狀態仍是開啟" 0 fleetctl status; silent "狀態" "e2e 已關閉"; git reset -q --hard HEAD~1
q git switch -q main; setcfg '.e2e="false"'; q git switch -q fleet/PROJ-70-toggle; ok "寫錯型別時維持開啟" 0 fleetctl status; silent "狀態" "e2e 已關閉"
q git switch -q main; setcfg '.e2e=false'; q git switch -q fleet/PROJ-70-toggle
ok "合併到主分支後關閉" 0 fleetctl status; says "狀態" "e2e 已關閉"; N=$(runs)
q fleetctl test unit; q fleetctl test security; ok "下一步不再要求 e2e" 0 fleetctl status; says "整合測試" "寫整合測試並執行"
ok "關閉時 verify 通過" 0 fleetctl verify; silent "沒有跑 e2e" "e2e"; ok "真的沒有執行" 0 test "$(runs)" = "$N"
ok "可以派 reviewer" 0 agent fleet:reviewer; review; q fleetctl verdict pass; ok "沒有 e2e 也能開 MR" 0 fleetctl mr-check; ok "也能 push" 0 push -u origin HEAD
ok "MR 描述" 0 fleetctl mr-body; says "寫明沒檢查" "沒有檢查**：e2e"
ok "不能單獨執行 e2e" 1 fleetctl test e2e; says "說明" "已在主分支"; mv $F/evidence/unit.json "$TMP/u"; ok "其他檢查仍然需要" 1 fleetctl mr-check; says "unit" "的 unit 沒有"; mv "$TMP/u" $F/evidence/unit.json
q git switch -q main; setcfg '.e2e=true'; q git switch -q fleet/PROJ-70-toggle; ok "重新開啟後要補跑" 1 fleetctl mr-check; says "e2e" "的 e2e 沒有"
# 用 e2e 重現的 bug，之後關閉 e2e
q fleetctl done; start BUG-71 tog --bug; F=tmp/fleet/BUG-71-tog; mkdir -p test/e2e; printf '//go:build e2e\n\npackage e2e\n\nimport "testing"\n\nfunc TestTog(t *testing.T) {}\n' >test/e2e/tog_test.go; commit t
B71=$(jq -r .body <<<"$(jq -n --arg b "$(cd "$P/tools/fleetcheck" && go run . body -repo "$T/app" -base HEAD -spec '' -name TestTog | sed -n 's/^F\t//p')" '{body:$b}')")
jq -n --arg b "$B71" '{base:"x",result:"REPRODUCED",package:"--e2e",test:"TestTog",body:$b}' >$F/evidence/repro.json; echo '--- PASS: TestTog (0s)' >$F/evidence/e2e.log
q git switch -q main; setcfg '.e2e=false'; q git switch -q fleet/BUG-71-tog; ok "關閉後不能拿舊的 e2e 紀錄當成通過" 1 fleetctl verify; says "說明" "但 e2e 已關閉"; ok "也不能用 e2e 重現" 1 fleetctl repro --e2e TestTog; says "說明" "已在主分支"
# 名詞表
q fleetctl done; git switch -q --no-track -c fleet-retro/G1 origin/main; echo '- st：出貨狀態' >.fleet/glossary.md; ok "retro 可以寫名詞表" 0 file fleet:lead "$PWD/.fleet/glossary.md"; ok "rd 不行" 2 file fleet:rd "$PWD/.fleet/glossary.md"
commit g; ok "名詞表可以 push" 0 push origin HEAD; ok "合併前沒有作用" 0 fleetctl rules rd; silent "名詞" "出貨狀態"
q git switch -q main; git merge -q fleet-retro/G1; CLAUDECODE='' git push -q origin main 2>/dev/null; git fetch -q; for r in lead planner rd qa reviewer; do ok "$r 讀得到名詞表" 0 fleetctl rules $r; says "$r" "出貨狀態"; done
setcfg '.e2e=true'

# ==== 多個 release 分支、多個服務的專案 ====
git init -q --bare "$T/multi.git"; git clone -q "$T/multi.git" "$T/multi" 2>/dev/null; cd "$T/multi" || exit 1; CLAUDE_PROJECT_DIR=$T/multi
printf 'module example.com/multi\n\ngo 1.21\n' >go.mod; printf 'package multi\n\nfunc A() int { return 1 }\n' >a.go; printf '/tmp/fleet/\n/.claude/worktrees/\nCLAUDE.local.md\n' >.gitignore; commit init
CLAUDECODE='' git push -q origin main 2>/dev/null; git remote set-head origin main; git switch -q -c release/r0066
api() { printf '{"swagger":"2.0","paths":{"/me":{"get":{"security":[{"k":[]}],"responses":{"200":{"schema":{"type":"object","properties":{"%s":{"type":"string"}}}}}}}}}' "$1"; } # 欄位名稱
docsgo() { printf '// Package docs Code generated by swaggo/swag. DO NOT EDIT\npackage docs\n\nconst docTemplate = `%s`\n' "$(api "$1" | sed 's/"swagger":"2.0"/"schemes": {{ marshal .Schemes }},"swagger":"2.0","info":{"title":"{{.Title}}"}/')"; }
mkdir -p .fleet cmd/admin/docs cmd/web/docs gen; api name >cmd/admin/docs/swagger.json; docsgo name >cmd/web/docs/docs.go; echo v1 >gen/src; echo v1 >gen/out
jq -n --argjson t "$TOOLS" '{main_branch:"main",require_worktree:false,e2e:false,base_branches:["release/*"],branch_name:"{base}/{type}/{key}_{slug}",tools:$t,
  api_spec:["cmd/*/docs/swagger.json","cmd/web/docs/docs.go"],commands:{unit:"go test ./...",generate:"cp gen/src gen/out"}}' >.fleet/config.json; commit fleet
git switch -q -c release/r0067; jq '.max_bounces=9' .fleet/config.json >c && mv c .fleet/config.json; commit r67; CLAUDECODE='' git push -q origin release/r0066 release/r0067 2>/dev/null; git fetch -q; q git switch -q release/r0066
ok "要指定基準分支" 1 fleetctl new CEX-1 export-csv; says "列出選項，新的在前" "release/r0067 release/r0066"; silent "不列不相關的分支" "main"
ok "不能用沒列出的分支" 1 fleetctl new CEX-1 export-csv --base feature/x; ok "不存在的 release" 1 fleetctl new CEX-1 export-csv --base release/r9999
ok "指定基準分支" 0 fleetctl new CEX-1 export-csv --base release/r0066; says "分支名稱" "r0066/feat/CEX-1_export-csv"; F=tmp/fleet/CEX-1-export-csv
ok "狀態" 0 fleetctl status; says "基準" "origin/release/r0066（MR 開到 release/r0066）"
B=r0066/feat/CEX-1_export-csv; q git switch -q main; ok "站在沒有設定的分支上，防護仍在" 2 sh_ fleet:lead "git push origin HEAD:release/r0066"
git switch -q --no-track -c $B origin/release/r0066; spec; q granted approve; echo '// 1' >>a.go; commit c1
ok "不能直接推 release 分支" 1 push origin HEAD:release/r0067; ok "使用者自己推需求內容也不行" 1 env CLAUDECODE= git push origin HEAD:release/r0066; ok "沒驗證不能推" 1 push origin HEAD
ok "多個服務都沒問題" 0 fleetctl test unit
api title >cmd/admin/docs/swagger.json; commit a; ok "其中一個服務改名" 1 fleetctl test unit; says "指出是哪個服務" "cmd/admin/docs/swagger.json 回應-欄位移除 GET /me 200.name"; git reset -q --hard HEAD~1
docsgo title >cmd/web/docs/docs.go; commit a; ok "只有 docs.go 也能檢查" 1 fleetctl test unit; says "指出是哪個服務" "cmd/web/docs/docs.go 回應-欄位移除 GET /me 200.name"; git reset -q --hard HEAD~1
git rm -q cmd/admin/docs/swagger.json; mkdir -p cmd/new/docs; api x >cmd/new/docs/swagger.json; commit a; ok "移除整份定義" 1 fleetctl test unit; says "指出檔案" "cmd/admin/docs/swagger.json API-整份定義檔被移除"; git reset -q --hard HEAD~1
mkdir -p cmd/new/docs; api x | sed 's/"security":\[{"k":\[\]}\],//' >cmd/new/docs/swagger.json; commit a; ok "新服務不影響兼容性" 0 fleetctl test unit; ok "但新的 API 仍要標示登入" 1 fleetctl test security; says "指出檔案" "cmd/new/docs/swagger.json API-新增但沒有標示"; git reset -q --hard HEAD~1
git rm -q cmd/web/docs/docs.go; commit a; ok "設定的檔案不見了要失敗" 1 fleetctl test unit; says "說明" "cmd/web/docs/docs.go 沒有加入 git"; git reset -q --hard HEAD~1
echo v2 >gen/src; commit g; ok "產生的檔案沒更新" 1 fleetctl test unit; says "列出檔案" " M gen/out"; git checkout -q .; ok "乾淨環境也會發現" 1 fleetctl verify; says "列出檔案" "gen/out"; git reset -q --hard HEAD~1
finish A; ok "可以推" 0 push -u origin HEAD; git fetch -q
ok "MR 要開到 release 分支" 2 sh_ fleet:lead "glab mr create --title x"; says "說明" "--target-branch release/r0066"; ok "不能開到別的 release" 2 sh_ fleet:lead "glab mr create --title x --target-branch release/r0067"; ok "開到正確的分支" 0 sh_ fleet:lead "glab mr create --title x --target-branch release/r0066"
# 需求紀錄不見時，靠分支名稱擋下
git commit -q --allow-empty -m z; mv $F "$TMP/hid"; ok "自訂名稱的分支，紀錄不見時也不能推" 1 push origin HEAD; says "說明" "找不到 $B"; mv "$TMP/hid" $F; echo CEX-1-export-csv >tmp/fleet/.current; git reset -q --hard HEAD~1
# 改到下一個 release
ok "改基準分支" 0 fleetctl base release/r0067; ok "先前的結果作廢" 1 fleetctl mr-check; says "unit" "的 unit 沒有"; ok "改讀新分支的設定" 0 fleetctl status; says "設定" "/ 9"; ok "只能改成允許的" 1 fleetctl base main2
q fleetctl base release/r0066; finish A; ok "改回來" 0 fleetctl mr-check
# 兩張票在不同 release
q fleetctl done; ok "另一個 release 的 bug" 0 fleetctl new CEX-2 fix-x --bug --base release/r0067; says "bug 用 fix" "r0067/fix/CEX-2_fix-x"; ok "沒票的名稱不留空的底線" 0 test "$(fleetctl done >/dev/null; fleetctl new - doc-x --base release/r0067 | sed 's/.*分支 \([^，]*\)，.*/\1/')" = r0067/feat/doc-x
F=$(echo tmp/fleet/*-doc-x); git switch -q --no-track -c r0067/feat/doc-x origin/release/r0067; spec; q granted approve; echo '// 2' >>a.go; commit c2; finish A
ok "各自用自己的基準檢查" 0 push origin HEAD; ok "推別張票時用那張票的基準" 0 push origin $B:refs/heads/copy
X=tmp/fleet/CEX-1-export-csv/state.json; jq '.bounces=5' $X >c && mv c $X; ok "上限也讀那張票的基準（3），不是目前的（9）" 1 push origin $B:refs/heads/copy2; says "說明" "退回次數已達上限"; jq '.bounces=0' $X >c && mv c $X
# 個人規則、retro
echo LOCAL >CLAUDE.local.md; ok "提示個人規則" 0 fleetctl rules rd; says "路徑" "CLAUDE.local.md"; ok "rd 不能改子目錄的 CLAUDE.md" 2 file fleet:rd "$PWD/cmd/web/CLAUDE.md"
git switch -q --no-track -c fleet-retro/x origin/release/r0067; echo r >cmd/web/CLAUDE.md; commit r; ok "retro 可以改服務目錄的 CLAUDE.md" 0 push origin HEAD
q fleetctl done; git switch -q --no-track -c fleet-retro/y origin/release/r0066; echo r >CLAUDE.md; commit r; ok "沒有進行中的需求，也能從 release 分支開 retro" 0 push origin HEAD; git fetch -q
ok "retro 的 MR 開到來源分支" 0 sh_ fleet:lead "glab mr create --title x --target-branch release/r0066"; ok "不能開錯" 2 sh_ fleet:lead "glab mr create --title x"
echo x >b.go; commit r; ok "仍不能夾帶程式" 1 push origin HEAD
# release 分支被刪除
q git switch -q r0067/feat/doc-x; q fleetctl use doc-x; git update-ref -d refs/remotes/origin/release/r0067; q git branch -D release/r0067; ok "基準分支不見時停止" 1 fleetctl status; says "說明" "fleetctl base"; ok "仍可更換" 0 fleetctl base release/r0066
cd "$T/app" || exit 1; CLAUDE_PROJECT_DIR=$T/app

# ==== 其他 ====
ok "可以讀票" 0 jira "" mcp__plugin_fleet_atlassian__getJiraIssue
for t in addCommentToJiraIssue editJiraIssue createJiraIssue transitionJiraIssue; do
  ok "lead 寫 $t 要確認" 0 jira fleet:lead mcp__plugin_fleet_atlassian__$t; says "確認視窗" '"permissionDecision": "ask"'; says "顯示內容" "留言內容-XYZ"; says "顯示工具" "$t"
  for r in fleet:rd fleet:qa fleet:planner fleet:reviewer ""; do ok "${r:-沒有角色}不能 $t" 2 jira "$r" mcp__plugin_fleet_atlassian__$t; done
done
ok "不認得的工具" 2 jira fleet:lead mcp__plugin_fleet_atlassian__doAnything
ok "讀票不需確認" 0 jira fleet:lead mcp__plugin_fleet_atlassian__getJiraIssue; silent "讀票" "ask"
ok "其他 Atlassian 連線不影響一般使用" 0 jira "" mcp__atlassian__createJiraIssue; ok "fleet 子角色不能用它寫入" 2 jira fleet:rd mcp__jira__createIssue
printf 'package app\nfunc  X( ) {}\n' >y.go; hook go-format.sh fleet:rd '{tool_input:{file_path:$p}}' --arg p "$PWD/y.go"; ok "自動 gofmt" 0 test -z "$(gofmt -l y.go)"; rm y.go
cp .fleet/config.json "$T/cfg"; echo '{壞掉' >.fleet/config.json; commit broken; CLAUDECODE='' git push -q --no-verify origin main 2>/dev/null; git fetch -q
git switch -q -c docs3; git commit -q --allow-empty -m d; ok "設定檔壞掉時不能 push" 1 push origin docs3; ok "仍能執行指令來修" 0 sh_ "" "ls"; ok "角色限制還在" 2 file fleet:reviewer "$PWD/app.go"; ok "指令也會說明" 1 fleetctl status; says "說明" "JSON"
NOJQ=$T/nojq; mkdir -p "$NOJQ"; for b in bash cat dirname git grep sed awk env; do ln -s "$(command -v $b)" "$NOJQ/$b"; done
OUT=$(printf '{"cwd":"%s"}' "$PWD" | PATH=$NOJQ "$S/guard-bash.sh" 2>&1); [ $? = 2 ] && good || bad "沒有 jq 時擋下"

echo "通過 ${pass}，失敗 $fail"; [ "$fail" = 0 ]
