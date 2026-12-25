#!/usr/bin/env bash
# Stop / SessionEnd(lead)：同步需求文件；MR 已開但還沒做 retro，就提醒一次。
. "$(dirname "$0")/lib.sh"
hook_init
mirror
[ "$ROLE" = lead ] && [ "$(in_json .hook_event_name)" != SessionEnd ] || exit 0
[ "$(in_json .stop_hook_active)" != true ] || exit 0
F=$(feature_dir) || exit 0
[ "$(state_get "$F" .phase)" = mr ] || exit 0
n=$(pending_interventions "$F"); b=$(jq -r '.bounce_log | length' "$F/state.json")
if [ "$n" -gt 0 ] || [ "$b" -gt 0 ] || is_bug "$F"; then
  block_stop "$(is_bug "$F" && echo "這是 bug，要回顧為什麼先前沒抓到。")這次有 $n 筆未處理的插手紀錄、$b 次退回。請用 Skill 工具執行 fleet:retro，再回報使用者。"
fi
exit 0
