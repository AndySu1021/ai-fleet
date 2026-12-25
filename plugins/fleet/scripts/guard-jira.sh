#!/usr/bin/env bash
# PreToolUse(Atlassian MCP)：讀取直接放行。寫入只有 lead 可以，而且每次都要使用者在確認視窗同意。
# 不認得的工具一律擋下。
. "$(dirname "$0")/lib.sh"
hook_init
tool=$(in_json .tool_name)
# 使用者自己另外連接的 Atlassian，只在 fleet 角色執行時限制
case $tool in mcp__plugin_fleet_*) ;; *) [ -n "$ROLE" ] || exit 0 ;; esac
name=${tool##*__}
case $name in
  get*|search*|lookup*|fetch|atlassianUserInfo) exit 0 ;;
  create*|edit*|add*|update*|transition*)
    [ "$ROLE" = lead ] || block "只有 lead 可以寫 Jira，其他角色請回報 lead"
    body=$(printf '%s' "$INPUT" | jq -r '.tool_input // {} | tojson' | cut -c1-1500)
    ask_user "要寫入 Jira？
工具：$name
內容：$body" ;;
esac
block "不認得的 Jira 工具（${name}）。請擬好文字交給使用者自己貼"
