#!/bin/bash
# =====================================================================
# install-web.sh - Start Web UI for Magento Installer
# Usage: ./install-web.sh                    -> http://localhost:8000 (this machine only)
#        ./install-web.sh --port=8080
#        ./install-web.sh --host=0.0.0.0     -> reachable from the network (token still required)
# The URL to open, including its ?token=..., is printed at startup.
# =====================================================================
set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PORT="8000"
BIND="127.0.0.1"
for arg in "$@"; do
  case "$arg" in
    --port=*) PORT="${arg#*=}" ;;
    --host=*) BIND="${arg#*=}" ;;
    --help|-h) echo "Usage: ./install-web.sh [--port=8000] [--host=127.0.0.1]"; exit 0 ;;
  esac
done
chmod +x "$SCRIPT_DIR/install.sh" "$SCRIPT_DIR/install-"*.sh "$SCRIPT_DIR/uninstall.sh" "$SCRIPT_DIR/reinstall.sh" "$SCRIPT_DIR/restore.sh" 2>/dev/null || true
echo "=========================================="
echo "  Magento Installer - Web UI"
echo "  Open the URL with ?token=... printed below"
echo "=========================================="
if ! command -v python3 >/dev/null 2>&1; then echo "[ERROR] python3 not found. Install: sudo apt-get install -y python3"; exit 1; fi
PORT="$PORT" HOST="$BIND" python3 "$SCRIPT_DIR/web-ui.py"