#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export GEM_HOME="${GEM_HOME:-$HOME/.gems}"
export PATH="$GEM_HOME/bin:$PATH"

# Load .env overrides if present
if [[ -f "$ROOT_DIR/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$ROOT_DIR/.env"
  set +a
fi

# Default to local Docker RustFS S3 (Rails automatically falls back to local disk if unreachable)
export S3_BUCKET="${S3_BUCKET:-tarkov-profile-pictures}"
export AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_ACCESS_KEY_ID="${AWS_ACCESS_KEY_ID:-tarkov_s3_key}"
export AWS_SECRET_ACCESS_KEY="${AWS_SECRET_ACCESS_KEY:-tarkov_s3_secret}"
export S3_ENDPOINT="${S3_ENDPOINT:-http://127.0.0.1:9000}"
export S3_FORCE_PATH_STYLE="${S3_FORCE_PATH_STYLE:-true}"
export PROFILE_PICTURE_CACHE_TTL="${PROFILE_PICTURE_CACHE_TTL:-3600}"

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

if [[ "${SKIP_DOCKER:-0}" != "1" ]] && command -v docker >/dev/null 2>&1; then
  echo "[0/3] Ensuring Postgres, Redis, and S3 (RustFS) containers are running..."
  (cd "$ROOT_DIR" && docker compose up -d postgres redis s3)
fi

echo "[1/3] Starting Rails API (market_core on http://127.0.0.1:3000, S3: ${S3_ENDPOINT:-AWS S3}/${S3_BUCKET})..."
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
if [[ -n "${LOCALAPPDATA:-}" && -x "$LOCALAPPDATA/Microsoft/dotnet/dotnet.exe" ]]; then
  "$LOCALAPPDATA/Microsoft/dotnet/dotnet.exe" run --no-launch-profile
else
  dotnet run --no-launch-profile
fi
