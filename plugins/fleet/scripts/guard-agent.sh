#!/usr/bin/env bash
# PreToolUse(Agent|SendMessage)：lead 派工或叫回角色時，確認前一關已經通過。
. "$(dirname "$0")/lib.sh"
hook_init
[ "$ROLE" = lead ] || exit 0
F=$(feature_dir) || F=
approved() { spec_approved "$F" || block "規格還沒核准，或核准後又被修改，請先請使用者核准"; }
ready() {
  [ -n "$F" ] || block "還沒有進行中的需求，請先執行 fleetctl new"
  approved
  ! over_limit "$F" || block "退回次數已達上限。請停下來向使用者說明，由他決定後執行 fleetctl bounce-reset"
}
# 上一個角色交件之後，又有不該改的檔案被改。可能是 AI，也可能是使用者自己改的，所以由使用者決定
hand_to() { # 接手的角色
  local v; v=$(role_violations "$F" "$(handoff_role "$F")")
  rm -f "$F/evidence/.handoff-next" "$F/evidence/.blocked"
  if git -C "$ROOT" rev-parse -q --verify MERGE_HEAD >/dev/null; then gdiff --name-only --diff-filter=U >"$F/evidence/.conflicts"
  else rm -f "$F/evidence/.conflicts"; fi
  if [ -z "$v" ]; then handoff_set "$F" "$1"; exit 0; fi
  # 使用者拒絕時交接點不能動，下次才會再問。允許的話，由 role-gate 換成新的
  printf '%s %s\n' "$(head_sha)" "$1" >"$F/evidence/.handoff-next"
  ask_user "這些檔案在上次交件之後被修改，不是由負責的角色改的：
$v
是你自己改的就按允許，會一併進入後面的測試與審核。不是的話請拒絕，並要 lead 還原。"
}
if [ "$(in_json .tool_name)" = SendMessage ]; then
  [ -n "$F" ] || exit 0
  ready; hand_to 被叫回的角色
fi
t=$(in_json .tool_input.subagent_type)
case $t in Explore) exit 0 ;; fleet:planner|fleet:rd|fleet:qa|fleet:reviewer) ;;
  *) block "只能派 fleet:planner、fleet:rd、fleet:qa、fleet:reviewer 或 Explore（收到「${t:-未指定}」）" ;; esac
ready
on_branch() { [ "$(git -C "$ROOT" branch --show-current)" = "$(state_get "$F" .branch)" ] || block "請先切換到分支 $(state_get "$F" .branch)"; }
committed() { is_clean || block "有未 commit 的改動，請先 commit"; }
case $t in
  fleet:rd) on_branch; [ -s "$F/plan.md" ] || block "還沒有 plan.md，請先派 fleet:planner" ;;
  fleet:qa) on_branch; committed; evidence_ok "$F" unit || block "目前 commit 的單元測試沒有通過紀錄，請先讓 rd 修好" ;;
  fleet:reviewer) on_branch; committed; all_verified "$F" || block "目前 commit 沒有在乾淨環境通過全部檢查，請先派 fleet:qa 執行 fleetctl verify" ;;
esac
hand_to "${t#fleet:}"
