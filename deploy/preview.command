#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if command -v node >/dev/null 2>&1; then
    runtime=$(command -v node)
elif [ -x /Applications/ChatGPT.app/Contents/Resources/node ]; then
    runtime=/Applications/ChatGPT.app/Contents/Resources/node
else
    echo '请先安装 Node.js 24。'
    exit 1
fi
if [ ! -d server/node_modules/ws ]; then
    (cd server && npm ci --ignore-scripts --no-audit --no-fund)
fi
unset APP_ORIGIN TIMELOG_TOKEN TIMELOG_TOKEN_FILE TIMELOG_ACCESS NODE_ENV
export PORT=4317
export DATA_DIR="/private/tmp/timelog-local-$(id -u)-dev"
echo 'TimeLog 本机测试库。临时记录可能在重启后清除。按 Control-C 停止服务。'
exec "$runtime" server/main.mjs
