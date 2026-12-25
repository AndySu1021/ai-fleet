#!/usr/bin/env bash
# PreToolUse(Edit|Write)：每個角色只能改自己負責的檔案。用 Bash 改的由 role-gate.sh 在交接時檢查。
. "$(dirname "$0")/lib.sh"
hook_init
p=$(in_json '.tool_input.file_path // .tool_input.notebook_path')
[ -n "$p" ] || exit 0
case $p in /*) ;; *) p=$ROOT/$p ;; esac

# 解析成實體路徑，處理 .. 與符號連結（檔案可能還不存在）
d=$(dirname "$p"); rest=/$(basename "$p")
while [ ! -d "$d" ]; do rest=/$(basename "$d")$rest; d=$(dirname "$d"); done
p=$(cd "$d" && pwd -P)$rest
case $rest in */../*|*/..) block "路徑不可包含 .." ;; esac
case $p in "$ROOT"/*) rel=${p#"$ROOT"/} ;; *) rel= ;; esac
if [ -z "$rel" ]; then
  [ -z "$ROLE" ] || block "$ROLE 不能修改專案外的檔案：$p"
  exit 0
fi
why=$(role_may "$ROLE" "$rel") || block "${ROLE:-目前的 session} 不能修改 ${rel}。$why"
exit 0
