#!/bin/sh
# Opens the Holix desktop client in its own window when a browser is available.
set -eu
root="${HOLIX_DESKTOP_ROOT:-/usr/share/holix-desktop}"
agent="${HOLIX_BIN:-/usr/lib/holix-desktop/holix/holix}"
port="${HOLIX_DESKTOP_PORT:-8094}"
gateway="${HOLIX_GATEWAY:-https://messengers.holix-agent.ru}"
home="${HOLIX_HOME:-$HOME/.local/share/holix-desktop/agent}"
export HOLIX_BIN="$agent"
export HOLIX_HOME="$home"
if [ -x "$agent" ] && [ ! -f "$home/.bootstrapped" ]; then
  mkdir -p "$home"
  "$agent" bootstrap -y --skip-telegram --skip-mikrollm --skip-search --skip-lsp --profile dialogue --lang ru || true
  touch "$home/.bootstrapped"
fi
python3 "$root/server.py" --host 127.0.0.1 --port "$port" --gateway "$gateway" --profile default >/tmp/holix-desktop.log 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT INT TERM
sleep 0.6
url="http://127.0.0.1:$port"
if command -v xdg-open >/dev/null 2>&1; then
  xdg-open "$url"
else
  echo "Откройте $url"
fi
wait "$server"
