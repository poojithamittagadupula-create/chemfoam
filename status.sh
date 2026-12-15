#!/usr/bin/env bash
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/common.sh"

if server_running; then
  echo "🟢 ChemFoam is ACTIVE and running in background!"
  if [ ! -s "$TUNNEL_URL_FILE" ]; then
    url=$(grep -Eo 'https://[a-z0-9-]+\.trycloudflare\.com' "$TUNNEL_LOG" 2>/dev/null | head -n 1)
    [ -n "$url" ] && pgrep -f "cloudflared tunnel" > /dev/null && echo "$url" > "$TUNNEL_URL_FILE"
  fi
  print_links
else
  echo "🔴 ChemFoam is NOT running."
  echo "👉 Start it with: ./start.sh"
fi
