#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep development builds separate, including their bundle ID and preferences.
destination="$HOME/Applications"
target="$destination/Token Receipt Dev.app"
if [[ -e "$target" || -L "$target" ]]; then
    echo "已有同名应用，保留原安装。可运行 Scripts/build-local.sh 在项目内构建。" >&2
    exit 1
fi
exec Scripts/build-local.sh dev "$destination"
