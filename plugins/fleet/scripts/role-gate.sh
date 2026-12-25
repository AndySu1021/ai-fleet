#!/usr/bin/env bash
# SubagentStop：角色交件前的檢查。不論用什麼工具，改了不該改的檔案都會在這裡發現。
. "$(dirname "$0")/lib.sh"
hook_init
[ -n "$ROLE" ] && [ "$ROLE" != lead ] || exit 0
F=$(feature_dir) || exit 0
trap mirror EXIT
CTL="$(dirname "$0")/../bin/fleetctl"
key=$(in_json .agent_id | tr -cd 'A-Za-z0-9_-'); cnt=$F/evidence/.gate-${key:-x}
n=$(cat "$cnt" 2>/dev/null || echo 0)
# 同一次派工最多擋 3 次，避免無限迴圈。放行後沒有通過紀錄，後面的關卡仍然過不了
retry() {
  if [ "$n" -ge 3 ]; then rm -f "$cnt"; exit 0; fi
  echo $((n + 1)) >"$cnt"; block_stop "還不能交件：$1"
}
handoff_accept "$F"
v=$(role_violations "$F" "$ROLE")
[ -z "$v" ] || retry "改了不屬於這個角色的檔案，請還原：
$v"
if [ "$ROLE" = rd ]; then
  # 用 fleetctl blocked 記錄，或在回報開頭寫 BLOCKED，就不檢查測試
  if [ ! -f "$F/evidence/.blocked" ] && ! in_json .last_assistant_message | head -n 3 | grep -Eq '^[*_# ]*BLOCKED'; then
    is_clean || retry "有未 commit 的改動，請 commit 後再結束。無法繼續時執行 fleetctl blocked \"<原因>\""
    for k in unit security; do
      evidence_ok "$F" "$k" && continue
      out=$(cd "$ROOT" && "$CTL" test "$k" 2>&1) || retry "$out"
    done
  fi
fi
rm -f "$cnt"
# 留下未 commit 的檔案時（例如 BLOCKED），那些仍算這個角色改的
if is_clean; then handoff_set "$F" lead; else handoff_set "$F" "$ROLE"; fi
exit 0
