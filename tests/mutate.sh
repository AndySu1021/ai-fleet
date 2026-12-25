#!/usr/bin/env bash
# 確認測試真的抓得到問題：逐一弄壞每道檢查，tests/run.sh 必須失敗。
# 用法：tests/mutate.sh [只跑名稱含有這段文字的]。需要 perl。約 1 小時，JOBS=4 可調整同時執行數。
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd -P); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
GOCACHE=$(go env GOCACHE); export GOCACHE
export HERE T
one() { # 名稱|檔案|perl 運算式
  local name=${1%%|*} rest=${1#*|} f x d; f=${rest%%|*}; x=${rest#*|}
  d=$(mktemp -d "$T/m.XXXXXX"); cp -R "$HERE/plugins" "$HERE/tests" "$d/"
  perl -0pi -e "$x" "$d/plugins/fleet/$f"
  if cmp -s "$d/plugins/fleet/$f" "$HERE/plugins/fleet/$f"; then echo "？ 沒有改到程式，請更新：$name"
  elif FAILFAST=1 "$d/tests/run.sh" >/dev/null 2>&1; then echo "✗ 測試沒有發現：$name"
  else echo "✓ $name"; fi
}
export -f one
grep -v '^#' <<'LIST' | grep -F -- "${1:-}" | tr '\n' '\0' | xargs -0 -P "${JOBS:-2}" -I{} bash -c 'one "$1"' _ {} | tee "$T/out"
mr-check 不看規格核准|bin/fleetctl|s/spec_approved "\$d" \|\| printf/true || printf/
mr-check 不看問題|bin/fleetctl|s/\n  question_problems "\$d"//
mr-check 不看退回上限|bin/fleetctl|s/! over_limit "\$d" \|\| printf/true || printf/
mr-check 不看重現|bin/fleetctl|s/if is_bug "\$d"; then repro_at/if false; then repro_at/
mr-check 不看三項檢查|bin/fleetctl|s/verified_at "\$d" "\$k" "\$sha" \|\| printf/true || printf/
mr-check 接受非乾淨環境|scripts/lib.sh|s/verified_at\(\) \{ evidence_at "\$1" "\$2" "\$3" && .*?; \}/verified_at() { evidence_at "\$1" "\$2" "\$3"; }/
mr-check 不看審核|bin/fleetctl|s/evidence_at "\$d" review "\$sha" \|\| printf/true || printf/
mr-check 不看假設|bin/fleetctl|s/\[ -n "\$\(open_questions "\$d" 可假設\)" \] && \[ "\$\{3:-\}"/false \&\& [ "\${3:-}"/
mr-check 不看分支|bin/fleetctl|s/\[ "\$b" = "\$\(state_get "\$F" .branch\)" \] \|\| miss/true || miss/
mr-check 不看未 commit|bin/fleetctl|s/is_clean \|\| miss/true || miss/
mr-check 不看重疊|bin/fleetctl|s/\[ -z "\$same" \] \|\| printf/true || printf/
mr-check 不看雙方 migration|bin/fleetctl|s/same='兩邊都新增了.*?'/same=/
mr-check 不 fetch|bin/fleetctl|s/if has_remote && ! git -C "\$ROOT" fetch/if false \&\& ! git fetch/
mr-check 不掃描描述|bin/fleetctl|s/x=\$\(mr_text "\$d" \| scan_text\) \|\| k=\$\?/x=/
證據不看 commit|scripts/lib.sh|s/'\.sha \+ " " \+ \.result'/'.result'/; s/= "\$3 PASS" \]/= "PASS" ]/
mr-body 不掃描|bin/fleetctl|s/x=\$\(printf '%s\\n' "\$t" \| scan_text\) \|\| rc=\$\?/x=/
mr-body 不跳脫指令|bin/fleetctl|s/\} \| sed 's\|\^.*?\n/}\n/
看不懂的問題不擋|bin/fleetctl|s/x=\$\(bad_questions "\$1"\)/x=/
問題格式放寬|scripts/lib.sh|s/grep -vE '\^- \\\[\[ x\]\\\] Q\[0-9\]\+ .*?'/grep -vE '^. '/
擋開工不擋|bin/fleetctl|s/x=\$\(open_questions "\$1" 擋開工\)/x=/
核准不需憑證|bin/fleetctl|s/  need_grant "approve \$sha"\n//
核准不看必填|bin/fleetctl|s/! grep -q '<!-- 必填 -->' "\$F\/spec.md"/true/
憑證不比對內容|scripts/lib.sh|s/\[ -f "\$f" \] && \[ "\$\(cat "\$f"\)" = "\$1" \]/[ -f "\$f" ]/
憑證不失效|scripts/guard-bash.sh|s/\|\| grant_clear\n/|| :\n/
確認可夾在其他指令|scripts/guard-bash.sh|s/need_alone\(\) \{.*?\n/need_alone() { :; }\n/
任何角色都能請求同意|scripts/guard-bash.sh|s/only_lead\(\) \{.*?\n/only_lead() { :; }\n/
任何人都能下審核結論|scripts/guard-bash.sh|s/\[ "\$ROLE" = reviewer \] \|\| block/true || block/
不展開 bash -c|scripts/guard-bash.sh|s/if \[ -n "\$rest" \] && /if false \&\& /
不展開 \$( )|scripts/guard-bash.sh|s/\[ "\$2" -gt 4 \] \|\| split_cmd "\$\{line#\?\}"/true || split_cmd x/
不還原換行|scripts/guard-bash.sh|s/ \| tr '\\035' '\\n'//
不擋 force|scripts/guard-bash.sh|s/--force\|--force-with-lease\*/--zzz/
不擋 + 推送|scripts/guard-bash.sh|s/case \$a in \+\*\) block "不可 force push" ;; esac/:/
不擋 no-verify|scripts/guard-bash.sh|s/case \$a in --no-verify\) block/case \$a in --zzz) block/
不擋短參數 -n|scripts/guard-bash.sh|s/in \*n\*\) block/in *ZZ*) block/
不擋 hooksPath|scripts/guard-bash.sh|s/-c\) case \$\{2:-\} in .*? esac; shift/-c) shift/
不擋 glab merge|scripts/guard-bash.sh|s/"mr merge"\|"mr accept"\|"mr approve"\) block/zzz) block/
不擋 glab api merge|scripts/guard-bash.sh|s/\*"\/merge "\*\|/*zzz*|/
不擋 Draft 轉正式|scripts/guard-bash.sh|s/--ready\|-r\) if/--zzz) if/
MR 不比對遠端|scripts/guard-bash.sh|s/= "\$\(head_sha\)" \] \|\|\n/= x ] || true ||\n/
MR 不檢查|scripts/guard-bash.sh|s/out=\$\(cd "\$ROOT" && "\$CTL" mr-check \$draft 2>&1\) \|\| block "\$out"/:/
狀態檔可重新導向|scripts/guard-bash.sh|s/if \[ "\$\{w\[i\]\}" = ">" \] &&/if false \&\&/
狀態檔可 rm|scripts/guard-bash.sh|s/rm\|mv\|cp\|tee/zzz/
pre-push 不擋主分支|bin/fleetctl|s/if is_main_name "\$rref" && \[ -n/if false \&\& [ -n/
pre-push 需求可推主分支|bin/fleetctl|s/if is_main_name "\$rref"; then echo/if false; then echo/
pre-push 只看目前需求|bin/fleetctl|s/own=\$\(features_of "\$lsha"\) \|\| \{ bad=1; continue; \}/own=\$(feature_dir); [ "\$(state_get "\$own" .branch)" = "\$rref" ] || own=/
pre-push 不看遠端分支|bin/fleetctl|s/ "refs\/remotes\/origin\/\$b"; do/; do/
路徑空白沒處理|bin/fleetctl|s/all_features \| while IFS= read -r d; do/for d in \$(all_features); do/
查詢 MR 也改階段|scripts/after-bash.sh|s/grep -Ec 'glab\(.*?'/grep -Ec 'glab .*mr .*(create|new)'/
開 MR 失敗也改階段|scripts/after-bash.sh|s/\[ "\$\(printf .*?&&\n/true \&\&\n/
推送選項可開 MR|scripts/guard-bash.sh|s/case \$a in merge_request\.\*\) block "[^"]*" ;; esac; continue/continue/
API 可開 MR|scripts/guard-bash.sh|s/if \[ -n "\$write" \]/if false/
可移除 CLAUDECODE|scripts/guard-bash.sh|s/CLAUDECODE\|CLAUDECODE=\*\) block/zzz) block/
只看第一個程式|scripts/guard-bash.sh|s/\[ -z "\$found" \] \|\| continue/[ "\$p" = "\$first" ] || continue/
磁碟滿時放行|scripts/guard-bash.sh|s/done < <\(printf '%s\\n' "\$SEGS"\)\n.*?\n/done <<EOF_X\n\$SEGS\nEOF_X\n/
子代理會清掉同意|scripts/guard-bash.sh|s/\[ -n "\$AGENT_ID" \] \|\| grant_clear/grant_clear/
子代理可請求同意|scripts/guard-bash.sh|s/\[ -z "\$AGENT_ID" \] && //
例外檔算越權|scripts/lib.sh|s/''\|\.fleet\/compat-allow\.txt\|\.fleet\/security-allow\.txt\) continue/'') continue/
改寫歷史算到別人|scripts/lib.sh|s/elif ! git -C "\$ROOT" cat-file -e .*?; then from/else from/
當機不算重現|bin/fleetctl|s/\{ \[ "\$pkg" != --e2e \] &&/{ false \&\&/
相依的票要兩個都過|bin/fleetctl|s/then ok=1; break; fi/then :; fi/
HEAD 改變不擋|bin/fleetctl|s/\[ "\$\(head_sha\)" = "\$sha" \] \|\| die/true || die/
只掃根模組|scripts/security.sh|s/go_modules\(\) \{.*?\n/go_modules() { echo .; }\n/
gosec 不看解析錯誤|scripts/security.sh|s/ and \(\(\."Golang errors" \/\/ \{\}\) \| length\) == 0//
main_branch 沒作用|scripts/lib.sh|s/if \[ -n "\$want" \] && /if false \&\& /
pre-push 不擋未驗證|bin/fleetctl|s/miss=\$\(mr_problems "\$d" "\$lsha" --draft\)/miss=/
pre-push 不檢查 retro|bin/fleetctl|s/miss=\$\(retro_problems "\$lsha"\)/miss=/
retro 不掃機密|bin/fleetctl|s/leak=\$\(gdiff "\$ref\.\.\.\$1" \| scan_text\) \|\| printf/true || printf/
原本的 pre-push 不執行|bin/fleetctl|s/if \[ -x "\\\$prev" \]/if false/
hooksPath 不提醒|bin/fleetctl|s/if \[ -n "\$\(git -C "\$ROOT" config --get core\.hooksPath \|\| true\)" \]; then/if false; then/
設定用分支的|scripts/lib.sh|s/CFG=\$\(git -C "\$ROOT" show "\$MAIN_REF:\.fleet\/config\.json" 2>\/dev\/null\) \|\| CFG=/:/
規則用分支的|bin/fleetctl|s/git -C "\$ROOT" show "\$MAIN_REF:\.fleet\/rules\/\$1\.md" 2>\/dev\/null/cat "\$ROOT\/.fleet\/rules\/\$1.md"/
設定壞掉時放行|bin/fleetctl|s/\[ \$rc != 2 \] \|\| die/true || die/
主分支不存在時放行|bin/fleetctl|s/\[ \$rc != 3 \] \|\| die/true || die/
狀態檔讀不到時當成沒有|bin/fleetctl|s/刪除該目錄" >&2; exit 1; \}/刪除該目錄" >\&2; continue; }/
不讀 main_branch 上的設定|scripts/lib.sh|s/MAIN_REF=origin\/\$want; read_main_cfg/MAIN_REF=origin\/\$want/
開始前的當機也算重現|bin/fleetctl|s/r && \/\^FAIL\//\/^FAIL\//
reviewer 不看未 commit|scripts/guard-agent.sh|s/fleet:reviewer\) on_branch; committed;/fleet:reviewer) on_branch;/
相對路徑可改狀態檔|scripts/guard-bash.sh|s/ "\$\{ART_REL##\*\/\}"\/\*\/state\.json\|"\$\{ART_REL##\*\/\}"\/\*\/evidence\*\) return 0 ;;//
可刪除整個需求目錄|scripts/guard-bash.sh|s/case "\$ART_REL\/" in "\$p"\/\*\) return 0 ;; esac/:/
MR 不看目標分支|scripts/guard-bash.sh|s/\[ "\$2" = "\$want" \] \|\| block/true || block/
e2e 衝突沒人能解|scripts/lib.sh|s/\| has_line "\$2" && return 0/| has_line zzz \&\& return 0/
快轉合併算成角色改的|scripts/lib.sh|s/ "\^\$MAIN_REF"//
允許後不換交接點|scripts/guard-bash.sh|s/\|\| handoff_accept "\$F"/|| :/
BLOCKED 留下的檔案算成 lead|scripts/role-gate.sh|s/else handoff_set "\$F" "\$ROLE"/else handoff_set "\$F" lead/
測試目錄的 migration 不檢查|tools/fleetcheck/main.go|s/ && !strings\.Contains\(strings\.ToLower\(file\), "migrat"\)//
IF NOT EXISTS 當成新表|tools/fleetcheck/main.go|s/TABLE\\\\s\+`\?/TABLE\\\\s+(?:IF\\\\s+NOT\\\\s+EXISTS\\\\s+)?`?/
沒有 jq 時放行|scripts/lib.sh|s/    block "需要 jq，請先安裝"/    exit 0/
rd 不看未 commit|scripts/role-gate.sh|s/is_clean \|\| retry/true || retry/
rd 不跑檢查|scripts/role-gate.sh|s/for k in unit security/for k in/
rd 不跑安全檢查|scripts/role-gate.sh|s/for k in unit security/for k in unit/
不檢查越權改檔|scripts/role-gate.sh|s/\[ -z "\$v" \] \|\| retry/true || retry/
越權只看未 commit|scripts/lib.sh|s/rev-list --first-parent "\$1\.\.HEAD"/rev-list -0 HEAD/
越權只看已 commit|scripts/lib.sh|s/git -C "\$ROOT" -c core\.quotepath=off status --porcelain --no-renames --untracked-files=all \| cut -c4-/:/
派工不看核准|scripts/guard-agent.sh|s/\n  approved\n/\n/
派工不看上限|scripts/guard-agent.sh|s/! over_limit "\$F" \|\| block/true || block/
派工不看越權改檔|scripts/guard-agent.sh|s/if \[ -z "\$v" \]; then/if true; then/
拒絕後不再問|scripts/guard-agent.sh|s/printf .*?handoff-next"/handoff_set "\$F" "\$1"/
qa 不看未 commit|scripts/guard-agent.sh|s/is_clean \|\| block/true || block/
合併結果算成角色改的|scripts/lib.sh|s/--remerge-diff "\$c"/-m --first-parent "\$c"/
衝突時算成 lead 改的|scripts/lib.sh|s/rev-parse -q --verify MERGE_HEAD/rev-parse -q --verify NOPE/
中斷的角色算成 lead|scripts/lib.sh|s/echo "\$\{r:-lead\}"/echo lead/
派工不看分支|scripts/guard-agent.sh|s/on_branch\(\) \{.*?\n/on_branch() { :; }\n/
派工不看計畫|scripts/guard-agent.sh|s/\[ -s "\$F\/plan\.md" \] \|\| block/true || block/
派 qa 不看單元測試|scripts/guard-agent.sh|s/evidence_ok "\$F" unit \|\| block/true || block/
派 reviewer 不看驗證|scripts/guard-agent.sh|s/all_verified "\$F" \|\| block/true || block/
可派任何 agent|scripts/guard-agent.sh|s/\n  \*\) block "只能派.*?\n/\n  *) exit 0 ;; esac\n/
叫回角色不檢查|scripts/guard-agent.sh|s/\n  ready; hand_to 被叫回的角色/\n  exit 0/
Write 可改狀態檔|scripts/guard-paths.sh|s/role_may "[^"]*"/true/g
需求紀錄不見仍可推|bin/fleetctl|s/if \[ -z "\$own" \] &&/if false \&\&/
掃描不用獨立程序|bin/fleetctl|s/run_security\(\) \{.*?\n/run_security() { security_findings "\$1" "\$(base_sha)"; }\n/
e2e 開關沒作用|scripts/lib.sh|s/then E2E=; CHECKS="unit security"; fi/then :; fi/
e2e 開關寫錯也關閉|scripts/lib.sh|s/\.e2e == false/has("e2e") and .e2e != true/
關閉 e2e 時沒寫進 MR|bin/fleetctl|s/\[ -n "\$E2E" \] \|\| echo "- \*\*沒有檢查/true || echo "- **沒有檢查/
關閉後拿舊的 e2e 紀錄|bin/fleetctl|s/if \[ "\$pkg" = --e2e \] && \[ -z "\$E2E" \]/if false/
關閉後仍可單獨跑 e2e|bin/fleetctl|s/need_e2e\(\) \{.*?\n/need_e2e() { :; }\n/
名詞表用分支的|bin/fleetctl|s/git -C "\$ROOT" show "\$MAIN_REF:\.fleet\/glossary\.md"/cat "\$ROOT\/.fleet\/glossary.md"/
只檢查第一份 API 定義|bin/fleetctl|s/then \.\[\] else/then .[0] else/
萬用字元不加檔名|tools/fleetcheck/main.go|s/many := .*?\n/many := false\n/
移除整份定義不算|tools/fleetcheck/main.go|s/if !cur\.set\[file\]/if false/
設定的檔案不見仍通過|tools/fleetcheck/main.go|s/if !cur\.has\(p\)/if false/
新服務不檢查登入|tools/fleetcheck/main.go|s/\t\tids, err := check\(o, n\)/\t\tif !old.set[file] {\n\t\t\tcontinue\n\t\t}\n\t\tids, err := check(o, n)/
產生檔沒更新不管|bin/fleetctl|s/\[ -z "\$s" \] \|\| \{ echo "執行 commands/true || { echo "執行 commands/
release 分支不保護|scripts/lib.sh|s/case \$1 in \$p\) return 0 ;; esac/case \$1 in zz) return 0 ;; esac/
不用問基準分支|bin/fleetctl|s/if \[ -z "\$base" \] && \[ -n "\$BASES" \]/if false/
基準分支不檢查|bin/fleetctl|s/check_base\(\) \{ # 分支\n/check_base() { return 0\n/
不讀需求的基準|scripts/lib.sh|s/b=\$\(state_get "\$1" \.base 2>\/dev\/null\) \|\| b=/b=/
換基準後沿用結果|bin/fleetctl|s/for k in \$CHECKS e2e review repro-pass; do rm/for k in zz; do rm/
自訂分支名稱認不得|bin/fleetctl|s/config --get-all fleet\.branch 2>\/dev\/null \| has_line "\$1"/config --get zz.zz/
推別張票用錯基準|bin/fleetctl|s/\n  use_base "\$d" \|\| printf .*?\n/\n/
retro 用錯基準|bin/fleetctl|s/\[ "\$c" -ge "\$min" \] \|\|/true ||/
站在沒設定的分支就放行|scripts/lib.sh|s/CFG=\$\(git -C "\$ROOT" show "origin\/\$want:\.fleet\/config\.json" 2>\/dev\/null\) \|\| CFG=\n/:\n/
審核不看表格|bin/fleetctl|s/miss="\$miss SEC-\$i"/:/
審核表格不看結果|bin/fleetctl|s/\(通過\|不適用\)/[^|]*/
審核不看結論|bin/fleetctl|s/grep -Eq '\^結論.*?' "\$F\/review\.md"/true/
審核不看 commit|bin/fleetctl|s/grep -qF "\$\(head_sha\)" "\$F\/review\.md"/true/
審核不看新增函式|bin/fleetctl|s/added=\$\(added_decls\) \|\| die.*?\n/added=\n/
審核退回不計次|bin/fleetctl|s/\[ "\$r" = PASS \] \|\| add_bounce.*?\n/:\n/
歸零不需同意|bin/fleetctl|s/need_grant bounce-reset; //
新增函式解析失敗時忽略|bin/fleetctl|s/o=\$\(fcheck decls "\$ROOT" "\$\(base_sha\)"\) \|\| return 1/o=\$(fcheck decls "\$ROOT" "\$(base_sha)") || true/
只掃整體不掃每個 commit|scripts/security.sh|s/each=\$\(leaks "\$1" "\$2\.\.HEAD"\) \|\|/each='[]' ||/
不掃合併後的內容|scripts/security.sh|s/all=\$\(leaks "\$1" "-1 \$squash"\) \|\|/all='[]' ||/
忽略 gitleaks:allow 註解|scripts/security.sh|s/ --ignore-gitleaks-allow//g
gosec 接受 nosec|scripts/security.sh|s/ -nosec//
gosec 不看檔案數|scripts/security.sh|s/ and \.Stats\.files > 0//
gosec 不分行|scripts/security.sh|s/finding "gosec \$rule \$f \$h \$rest"/finding "gosec \$rule \$f \$rest"/
gosec 只看起始行|scripts/security.sh|s/\.\[0\] <= \$l\[-1\] and \$l\[0\] <= \.\[1\]/.[0] <= \$l[0] and \$l[0] <= .[1]/
gosec 不分嚴重度|scripts/security.sh|s/select\(\.severity != "LOW" and \.confidence != "LOW"\)/select(true)/
gosec 壞掉時忽略|scripts/security.sh|s/\{ broken gosec; continue; \}/continue/g
govulncheck 壞掉時忽略|scripts/security.sh|s/\{ broken govulncheck; continue; \}/continue/g
gitleaks 壞掉時忽略|scripts/security.sh|s/\{ broken gitleaks; return; \}/return/g
不看檢查設定被改|scripts/security.sh|s/\n  scan_gate_files "\$@"//
不看 API 登入|scripts/security.sh|s/fcheck auth "\$1" "\$2"/echo OK/
沒讀到 OK 仍通過|bin/fleetctl|s/\|\| \{ echo "檢查沒有完整結束，視為沒有通過"; return 1; \}/|| true/
例外不需同意|bin/fleetctl|s/  need_grant "\$kind-allow.*?\n//
例外檔自己寫就算|bin/fleetctl|s/cat "\$COMMON\/fleet\/approvals" 2>\/dev\/null \| has_line "\$1 \$2"/true/
無法執行可用例外略過|bin/fleetctl|s/case \$id in \*無法執行\).*?\n/\n/
單元測試不含兼容檢查|bin/fleetctl|s/if \[ "\$rc" = 0 \] && \[ "\$kind" = unit \]; then check_compat/if false; then check_compat/
兼容問題不算失敗|bin/fleetctl|s/echo "\$\{title\}：\$id"; bad=1/echo "\${title}：\$id"/
verify 不用新的 checkout|bin/fleetctl|s/run_check "\$k" "\$CHECKOUT" true/run_check "\$k" "\$ROOT" true/
verify 不看未 commit|bin/fleetctl|s/is_clean \|\| die "有未 commit 的改動，請先 commit"/true/
verify 不看重現|bin/fleetctl|s/if \[ \$rc = 0 \] && is_bug "\$F"; then check_repro_pass/if false; then check_repro_pass/
重現不看修正前是否失敗|bin/fleetctl|s/if \[ \$rc = 0 \]; then tail -n 20 "\$log"; die.*?\n/\n/; s/grep -Eq -- "\^ \*--- FAIL: \$name\( \|\\\$\)" "\$log"/true/
重現接受編譯失敗|bin/fleetctl|s/grep -Eq -- "\^ \*--- FAIL: \$name\( \|\\\$\)" "\$log"/true/
重現不比對測試內容|bin/fleetctl|s/\[ "\$body" = "\$\(jq -r \.body "\$j"\)" \] \|\|/true ||/
重現名稱只比對開頭|bin/fleetctl|s/--- FAIL: \$name\( \|\\\$\)/--- FAIL: \$name/
略過重現不需同意|bin/fleetctl|s/    need_grant "repro-skip \$2"\n//
重現不開 race|bin/fleetctl|s/go test -race/go test/
未處理的插手算處理|scripts/lib.sh|s/print n \+ open \+ stray/print 0/
有未處理插手仍可結束|bin/fleetctl|s/\[ "\$\(pending_interventions "\$F"\)" = 0 \] \|\| die/true || die/
不同步文件|scripts/lib.sh|s/in_worktree \|\| return 0\n/return 0\n/
Bash 後不同步|scripts/after-bash.sh|s/mirror/:/g
結束時不同步|scripts/retro-gate.sh|s/mirror/:/g
主目錄修改不備份|scripts/lib.sh|s/cp "\$b" "\$\{b%\.md\}\.主目錄修改.*?\n/:\n/
可搶別的 worktree 的需求|scripts/lib.sh|s/owner_elsewhere\(\) \{\n/owner_elsewhere() {\n  return 1\n/
不要求 worktree|bin/fleetctl|s/if ! in_worktree && \[ "\$\(cfg/if false \&\& [ "\$(cfg/
票號比對放寬|bin/fleetctl|s/if \[\[ \$1 =~ \^\[A-Z\] \]\] && .*?\n/\n/; s/"\$1"-\*/"\$1"*/
Jira 可寫|scripts/guard-jira.sh|s/exit 2|block "/exit 0; block "/
Jira 寫入不用確認|scripts/guard-jira.sh|s/ask_user "/exit 0; ask_user "/
Jira 其他角色可寫|scripts/guard-jira.sh|s/\[ "\$ROLE" = lead \] \|\| block/true || block/
MR 後不更新階段|scripts/after-bash.sh|s/phase="mr"/phase="plan"/
LIST
n=$(grep -c '^✓' "$T/out"); b=$(grep -vc '^✓' "$T/out"); echo "發現 ${n}，沒發現 ${b}"; [ "$b" = 0 ]
