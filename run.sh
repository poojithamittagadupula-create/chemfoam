#!/usr/bin/env bash
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/common.sh"

stop_all
sleep 0.5
ensure_built

cleanup() {
  echo ""
  echo "🛑 Stopping ChemFoam..."
  kill $(jobs -p) 2>/dev/null || true
  stop_all
  exit 0
}
trap cleanup SIGINT SIGTERM

PORT=$PORT node server/src/server.js &
sleep 1
CHEMFOAM_SIGNALING_URL="ws://127.0.0.1:${PORT}" macos-host/.build/debug/chemfoam-host &
start_tunnel

echo ""
echo "============================================================="
echo "  🚀 ChemFoam Live (foreground) — press Ctrl+C to stop"
echo "============================================================="
print_links
echo "============================================================="
echo ""

wait
