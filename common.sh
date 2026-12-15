#!/usr/bin/env bash
# Shared configuration for ChemFoam scripts (sourced, not executed)

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$DIR"

PORT=${PORT:-3000}
LAN_IP=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || ifconfig | grep "inet " | grep -v 127.0.0.1 | awk '{print $2}' | head -n 1)
TUNNEL_LOG=/tmp/chemfoam-tunnel.log
TUNNEL_URL_FILE=/tmp/chemfoam-tunnel-url

# Access key: anyone holding it can control this Mac. Generated once, kept private (chmod 600).
TOKEN_FILE="$DIR/.chemfoam-token"
if [ ! -s "$TOKEN_FILE" ]; then
  (umask 077; openssl rand -hex 16 > "$TOKEN_FILE")
fi
CHEMFOAM_TOKEN=$(tr -d '[:space:]' < "$TOKEN_FILE")
export CHEMFOAM_TOKEN

# Self-signed TLS certificate for the LAN HTTPS link (browsers only allow hardware video
# decoding on secure pages). Regenerated automatically when the Mac's LAN IP changes.
HTTPS_PORT=${HTTPS_PORT:-3443}
TLS_DIR="$DIR/.chemfoam-tls"
ensure_cert() {
  mkdir -p "$TLS_DIR" && chmod 700 "$TLS_DIR"
  if [ -s "$TLS_DIR/cert.pem" ] && [ "$(cat "$TLS_DIR/ip" 2>/dev/null)" = "$LAN_IP" ]; then
    return 0
  fi
  cat > "$TLS_DIR/openssl.cnf" <<EOF_CNF
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = ChemFoam
[v3]
subjectAltName = DNS:localhost,IP:127.0.0.1${LAN_IP:+,IP:$LAN_IP}
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
EOF_CNF
  if (umask 077; openssl req -x509 -newkey rsa:2048 -nodes -days 825 -keyout "$TLS_DIR/key.pem" -out "$TLS_DIR/cert.pem" -config "$TLS_DIR/openssl.cnf" >/dev/null 2>&1); then
    echo "$LAN_IP" > "$TLS_DIR/ip"
  else
    echo "⚠️  Could not create HTTPS certificate; LAN viewers will use JPEG."
  fi
}
export CHEMFOAM_TLS_CERT="$TLS_DIR/cert.pem" CHEMFOAM_TLS_KEY="$TLS_DIR/key.pem" HTTPS_PORT

find_cloudflared() {
  command -v cloudflared 2>/dev/null || { [ -x /opt/homebrew/bin/cloudflared ] && echo /opt/homebrew/bin/cloudflared; } || { [ -x /usr/local/bin/cloudflared ] && echo /usr/local/bin/cloudflared; }
}

# Is the ChemFoam server answering? (HTTP check — works from any context, unlike lsof,
# which can't always see processes started by another app such as Terminal.)
server_running() {
  local code
  code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 2 "http://127.0.0.1:${PORT}/" 2>/dev/null)
  [ -n "$code" ] && [ "$code" != "000" ]
}

stop_all() {
  pkill -f "^node server/src/server\.js" 2>/dev/null || true
  lsof -ti tcp:${PORT} -sTCP:LISTEN 2>/dev/null | xargs -r kill -9 2>/dev/null || true
  lsof -ti tcp:${HTTPS_PORT} -sTCP:LISTEN 2>/dev/null | xargs -r kill -9 2>/dev/null || true
  pkill -x chemfoam-host 2>/dev/null || true
  pkill -f "cloudflared tunnel --no-autoupdate --url http://localhost:${PORT}" 2>/dev/null || true
  rm -f "$TUNNEL_URL_FILE"
}

ensure_built() {
  if [ ! -d "server/node_modules" ]; then
    echo "📦 Installing server dependencies..."
    if ! (cd server && npm install --no-audit --no-fund > /tmp/chemfoam-npm.log 2>&1); then
      echo "❌ npm install failed. Last lines of /tmp/chemfoam-npm.log:"
      tail -n 15 /tmp/chemfoam-npm.log
      rm -rf server/node_modules
      exit 1
    fi
  fi
  ensure_cert

  # Incremental build: near-instant when nothing changed, ~1 minute the first time
  local log=/tmp/chemfoam-build.log
  [ -x macos-host/.build/debug/chemfoam-host ] || echo "🔨 Building the macOS host (first time takes about a minute)..."
  if ! (cd macos-host && swift build > "$log" 2>&1); then
    echo ""
    echo "❌ Failed to build the macOS host. The compiler said:"
    echo "-------------------------------------------------------------"
    if grep -q "error:" "$log"; then grep -m 15 "error:" "$log"; else tail -n 20 "$log"; fi
    echo "-------------------------------------------------------------"
    echo "Full log: $log"
    if grep -qiE "not supported by the compiler|SDK is built with|could not build module|failed to build module|redefinition of module|no such module|invalid active developer path|unable to find utility|xcrun: error" "$log"; then
      echo ""
      echo "💡 This usually means Apple's Command Line Tools are outdated or don't match your macOS."
      echo "   Fix: open System Settings → General → Software Update and install any"
      echo "   'Command Line Tools' update, or reinstall them with:"
      echo "     sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install"
      echo "   then run ./start.sh again."
    fi
    exit 1
  fi
}

# Starts a Cloudflare quick tunnel (works from any network, no account needed).
# Set CHEMFOAM_TUNNEL=0 to disable.
start_tunnel() {
  [ "${CHEMFOAM_TUNNEL:-1}" = "0" ] && return 0
  local cf
  cf=$(find_cloudflared)
  if [ -z "$cf" ]; then
    echo "ℹ️  Internet access disabled: 'cloudflared' is not installed (brew install cloudflared)."
    return 0
  fi
  : > "$TUNNEL_LOG"
  nohup "$cf" tunnel --no-autoupdate --url "http://localhost:${PORT}" > "$TUNNEL_LOG" 2>&1 &
  for _ in $(seq 1 40); do
    local url
    url=$(grep -Eo 'https://[a-z0-9-]+\.trycloudflare\.com' "$TUNNEL_LOG" | head -n 1)
    if [ -n "$url" ]; then
      echo "$url" > "$TUNNEL_URL_FILE"
      return 0
    fi
    sleep 0.5
  done
  echo "⚠️  Tunnel did not come up yet; check $TUNNEL_LOG (./status.sh will show it once ready)."
}

print_links() {
  echo "📱 Same Wi-Fi:         http://${LAN_IP}:${PORT}/?k=${CHEMFOAM_TOKEN}"
  echo "   (no setup — hardware H.264 over WebRTC/UDP)"
  echo "⚡ Same Wi-Fi (lowest): https://${LAN_IP}:${HTTPS_PORT}/?k=${CHEMFOAM_TOKEN}"
  echo "   (first visit: 'Advanced/Show details' → 'Proceed/Visit website' — your Mac's own certificate)"
  echo "💻 This Mac:          http://localhost:${PORT}/?k=${CHEMFOAM_TOKEN}"
  if [ -s "$TUNNEL_URL_FILE" ]; then
    echo "🌍 Any network:       $(cat "$TUNNEL_URL_FILE")/?k=${CHEMFOAM_TOKEN}"
  fi
  echo "🔐 Keep these links private — anyone with one can control this Mac."
}
