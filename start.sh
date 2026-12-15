#!/usr/bin/env bash
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/common.sh"

stop_all
sleep 0.5
ensure_built

# Launch server and host completely detached from the terminal session
PORT=$PORT nohup node server/src/server.js > /tmp/chemfoam-server.log 2>&1 &
sleep 1
CHEMFOAM_SIGNALING_URL="ws://127.0.0.1:${PORT}" nohup macos-host/.build/debug/chemfoam-host > /tmp/chemfoam-host.log 2>&1 &
start_tunnel

# Disown processes so closing the terminal window never kills them
disown -a 2>/dev/null || true

echo ""
echo "============================================================="
echo "  🚀 ChemFoam is now running in the background"
echo "============================================================="
print_links
echo "-------------------------------------------------------------"
echo "💡 You can safely close this Terminal window."
echo "🛑 Stop: ./stop.sh      🔍 Status / links: ./status.sh"
echo "============================================================="
echo ""
