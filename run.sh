#!/usr/bin/env bash
# SnapFloat — 一键启停 / 命令行控制
# 用法:
#   ./run.sh start           启动（菜单栏出现相机图标）
#   ./run.sh stop            停止
#   ./run.sh restart         重启
#   ./run.sh build           重新编译
#   ./run.sh status          查看运行状态（转发给内置 CLI）
#   ./run.sh <CLI 命令...>    转发：capture / demo / mode / copy / save / close / log / selftest ...
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$ROOT/SnapFloat.app"
BIN="$APP/Contents/MacOS/SnapFloat"
PATTERN="SnapFloat.app/Contents/MacOS/SnapFloat"

running() { pgrep -f "$PATTERN" >/dev/null 2>&1; }

ensure_built() {
  if [ ! -x "$BIN" ]; then
    echo "未编译，先执行 build.sh ..."
    "$ROOT/build.sh"
  fi
}

case "${1:-start}" in
  start)
    ensure_built
    if running; then
      echo "已在运行 (PID $(pgrep -f "$PATTERN" | tr '\n' ' '))"
    else
      open "$APP"
      sleep 1
      if running; then
        echo "已启动。菜单栏出现 📷 图标；⌃⌥S 框选截图，⌃⌥F 整屏截图。"
        echo "首次使用需在 系统设置 → 隐私与安全性 → 屏幕录制 勾选 SnapFloat，然后重启应用。"
      else
        echo "启动失败：$APP"
        exit 1
      fi
    fi
    ;;
  stop)
    if running; then
      pkill -f "$PATTERN" && echo "已停止"
    else
      echo "未在运行"
    fi
    ;;
  restart)
    "$0" stop || true
    sleep 0.5
    "$0" start
    ;;
  build)
    "$ROOT/build.sh"
    ;;
  *)
    ensure_built
    exec "$BIN" "$@"
    ;;
esac
