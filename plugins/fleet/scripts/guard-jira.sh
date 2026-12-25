#!/usr/bin/env bash
# PreToolUse(Atlassian MCP)：只能讀，不能建立、修改或留言。不認得的工具一律擋下。
. "$(dirname "$0")/lib.sh"
hook_init
tool=$(in_json .tool_name)
# 使用者自己另外連接的 Atlassian，只在 fleet 角色執行時限制
case $tool in mcp__plugin_fleet_*) ;; *) [ -n "$ROLE" ] || exit 0 ;; esac
case ${tool##*__} in
  get*|search*|lookup*|fetch|atlassianUserInfo) exit 0 ;;
esac
block "Jira 只能讀取。要留言或改票，請擬好文字交給使用者自己貼"
