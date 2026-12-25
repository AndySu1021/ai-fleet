#!/usr/bin/env bash
# PostToolUse(Bash)：同步用 Bash 寫的需求文件；MR 成功開出後更新階段。
. "$(dirname "$0")/lib.sh"
hook_init
F=$(feature_dir) || exit 0
# 要看到 MR 的網址才算真的開好
if [ "$(in_json .tool_input.command | grep -Ec 'glab( +(-R|--repo|-g|--group)[ =][^ ]+)* +mr( +(-R|--repo)[ =][^ ]+)* +(create|new)( |$)')" != 0 ] &&
  [ "$(printf '%s' "$INPUT" | jq -c '.tool_response // ""' | grep -Ec '/merge_requests/[0-9]+')" != 0 ] &&
  [ "$(git -C "$ROOT" branch --show-current)" = "$(state_get "$F" .branch)" ]; then
  state_set "$F" '.phase="mr"'
fi
mirror
exit 0
