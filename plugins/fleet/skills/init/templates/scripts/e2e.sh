#!/bin/sh
# 啟動全新的環境跑 e2e，不論成敗都會清除。離開碼就是測試結果。
set -eu
cd "$(dirname "$0")/.."
project="e2e-$(date +%s)-$$"
dc() { docker compose -p "$project" -f compose.e2e.yml "$@"; }

cleanup() {
  rc=$?
  trap - EXIT
  if [ "$rc" -ne 0 ]; then
    echo "==== 服務 log（最後 200 行）===="
    dc logs --no-color --tail 200 || true
  fi
  dc down -v --remove-orphans --rmi local >/dev/null 2>&1 || true
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

dc build
dc run --rm e2e
