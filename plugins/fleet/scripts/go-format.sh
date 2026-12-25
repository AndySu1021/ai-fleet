#!/usr/bin/env bash
# PostToolUse(Edit|Write)：同步需求文件；改完 .go 自動排版，語法錯誤時回報給 Claude。
. "$(dirname "$0")/lib.sh"
hook_init
p=$(in_json .tool_input.file_path)
case $p in *.go) ;; */"$ART_REL"/*) mirror; exit 0 ;; *) exit 0 ;; esac
[ -f "$p" ] && command -v gofmt >/dev/null || exit 0
gofmt -w "$p" || exit 2
