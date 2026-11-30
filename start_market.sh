#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export GEM_HOME="${GEM_HOME:-$HOME/.gems}"
export PATH="$GEM_HOME/bin:$PATH"

RAILS_PID=""
GO_PID=""

cleanup() {
  echo ""
  echo "[launcher] Stopping Go bot engine & Rails API..."
  [[ -n "$GO_PID" ]] && kill "$GO_PID" 2>/dev/null || true
  [[ -n "$RAILS_PID" ]] && kill "$RAILS_PID" 2>/dev/null || true
  wait "$GO_PID" "$RAILS_PID" 2>/dev/null || true
  echo "[launcher] All services stopped."
}
trap cleanup EXIT INT TERM

echo "[1/3] Starting Rails API (market_core on http://127.0.0.1:3000)..."
(cd "$ROOT_DIR/market_core" && bin/rails server -p 3000 -b 127.0.0.1) &
RAILS_PID=$!

for i in $(seq 1 40); do
  if curl -sf http://127.0.0.1:3000/up >/dev/null 2>&1; then
    break
  fi
  sleep 0.25
done

echo "[2/3] Starting Go Bot Engine & WebSocket Hub (ws://127.0.0.1:8080/ws)..."
if [[ ! -x "$ROOT_DIR/go-market-engine/bin/market-engine" ]]; then
  echo "      Building go-market-engine binary..."
  (cd "$ROOT_DIR/go-market-engine" && go build -o bin/market-engine ./cmd/server)
fi
(cd "$ROOT_DIR/go-market-engine" && ./bin/market-engine) &
GO_PID=$!

for i in $(seq 1 30); do
  if curl -sf http://127.0.0.1:8080/health >/dev/null 2>&1; then
    break
  fi
  sleep 0.25
done

echo "[3/3] Launching Avalonia Desktop Terminal (MarketClient)..."
cd "$ROOT_DIR/MarketClient"
dotnet run --no-launch-profile
