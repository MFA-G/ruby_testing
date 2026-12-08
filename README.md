# Tarkov-Style Flea Market Simulator ("Ultimate Frankenstein" Stack)

A simulated *Escape from Tarkov*-style Flea Market where **30 autonomous trading bots** undercut listings, race to snipe underpriced deals, and drive market liquidity in real time while you browse, list, and buy items from a dark-mode desktop client.

## Architecture

| Service | Tech Stack | Port | Role |
| :--- | :--- | :--- | :--- |
| **`market_core/`** | Ruby on Rails 8.1 (API-only) | `:3000` | Economy source of truth: accounts, stash, dynamic Tarkov fee curve, atomic purchases (`SELECT ... FOR UPDATE`), REST API, Redis event publishing |
| **`go-market-engine/`** | Go 1.26 (Goroutines + `gorilla/websocket`) | `:8080` | 30 concurrent bot goroutines (12 Undercutters, 8 Snipers, 10 Hoarders), Redis Pub/Sub listener, real-time WebSocket broadcaster (`ws://127.0.0.1:8080/ws`) |
| **`MarketClient/`** | .NET 10 + C# + Avalonia UI 12 (MVVM) | Desktop | Cross-platform dark-mode trading terminal: Browse Market, My Stash / Sell (live fee preview modal), and Live Activity Log |
| **`docker-compose.yml`** | PostgreSQL 16 + Redis 7 | `:5433` / `:6379` | Shared ACID database (mapped to host `5433` to avoid colliding with local Postgres on `5432`) and Pub/Sub event bus |

---

## Complete Setup Guide (Fresh Clone)

### 1. Install Prerequisites

You need **Docker + Docker Compose v2**, **Ruby 3.3+ (with Bundler + PostgreSQL C headers)**, **Go 1.24+**, and the **.NET 10.0 SDK**.

#### Ubuntu / Debian Linux
```bash
# 1. Install Docker, Ruby, C headers for Rails native gems, Go, and .NET 10
sudo apt update && sudo apt install -y \
  docker.io docker-compose-v2 \
  build-essential ruby-full libpq-dev libyaml-dev libgmp-dev libssl-dev zlib1g-dev libffi-dev \
  golang-go dotnet-sdk-10.0

# 2. Enable Docker and add your user to the docker group
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
# Log out and back in (or run `su - "$USER"`) so `docker` works without `sudo`.
# Until you re-login, simply prefix Docker commands with `sudo`.

# 3. Configure user-space Ruby gems (avoids `sudo` permission errors) and install Bundler
echo 'export GEM_HOME="$HOME/.gems"' >> ~/.bashrc
echo 'export PATH="$HOME/.gems/bin:$PATH"' >> ~/.bashrc
export GEM_HOME="$HOME/.gems"
export PATH="$HOME/.gems/bin:$PATH"
gem install bundler
```

#### macOS (Homebrew)
```bash
brew install --cask docker
brew install ruby@3.3 libpq go dotnet@10
echo 'export PATH="$(brew --prefix ruby@3.3)/bin:$(brew --prefix libpq)/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
gem install bundler
```

#### Windows
Install **Docker Desktop**, **Ruby 3.3+ (RubyInstaller with DevKit)**, **Go 1.24+**, and **.NET 10.0 SDK** (or run the Rails + Go services inside WSL2 Ubuntu while running `MarketClient` natively on Windows).

---

### 2. Clone the Repository

```bash
git clone https://github.com/MFA-G/ruby_testing.git
cd ruby_testing
```

---

### 3. Start PostgreSQL & Redis (Docker Compose)

```bash
docker compose up -d
docker compose ps
```

Wait until both `tarkov_market_postgres` (port **`5433`**) and `tarkov_market_redis` (port **`6379`**) show **`healthy`**.

> *(If your shell hasn't picked up the `docker` group yet, run `sudo docker compose up -d`.)*

---

### 4. Bootstrap All Three Services

#### A. Ruby on Rails API (`market_core`)
```bash
cd market_core
bundle install
bin/rails db:prepare
bin/rails db:seed
cd ..
```
This creates `flea_market_development` and `flea_market_test`, runs all 5 migrations, and seeds **16 Tarkov items**, your player account (`player_1` with `2,500,000 ₽` + starting stash), **30 autonomous bot accounts**, and **32 initial active listings**.

> **Note on `master.key`:** `market_core/config/master.key` is intentionally gitignored. Development and test environments use local defaults / environment variables and do **not** require `master.key`.

#### B. Go Bot Engine (`go-market-engine`)
```bash
cd go-market-engine
go mod download
go build -o bin/market-engine ./cmd/server
cd ..
```

#### C. .NET Avalonia Desktop Client (`MarketClient`)
```bash
cd MarketClient
dotnet restore
dotnet build
cd ..
```

---

### 5. Run the Full Stack

#### Option A — One-Command Launcher (Linux / macOS)
From the repository root:
```bash
chmod +x start_market.sh
./start_market.sh
```
This boots Rails (`:3000`), waits for `/up`, boots the Go 30-bot engine (`:8080`), waits for `/health`, and launches the Avalonia desktop terminal. Closing the desktop window (or pressing `Ctrl+C`) gracefully shuts down Go and Rails automatically.

#### Option B — Run Each Service in Its Own Terminal (Linux / macOS / Windows)
```bash
# Terminal 1 — Rails Core API (:3000)
cd market_core && bin/rails server -p 3000 -b 127.0.0.1

# Terminal 2 — Go 30-Bot Engine & WebSocket Hub (:8080)
cd go-market-engine && go run ./cmd/server

# Terminal 3 — Avalonia Desktop Terminal
cd MarketClient && dotnet run
```

---

### 6. First Things to Try Once Launched

1. Verify the top HUD shows **`player_1`**, **`2,500,000 ₽`**, and a green **`LIVE`** WebSocket badge.
2. In **BROWSE MARKET**, filter by `Medical` or search `Salewa` and click **PURCHASE**.
3. Open **MY STASH / SELL** → click **LIST ON MARKET** on any item → click **`Dump -25% (Bait Snipers)`** → click **PLACE OFFER**. Watch the 8 Go Sniper goroutines immediately race to buy your item and credit your Roubles live!
4. Inspect live bot race telemetry anytime:
   ```bash
   curl http://127.0.0.1:8080/health
   ```

---

## Stopping Everything Cleanly

Always stop **outside-in** (clients & bots → Rails API → databases):

1. **Application services:** Close the Avalonia window or press `Ctrl+C` in the `./start_market.sh` terminal (or press `Ctrl+C` in each separate terminal in order: **Go → Avalonia → Rails**).
2. **Infrastructure containers:**
   ```bash
   # Stop containers (preserves all Postgres & Redis data)
   docker compose stop

   # Or stop and remove containers (named volumes still preserve your DB data)
   docker compose down

   # Reset database completely to re-seed from scratch
   docker compose down -v
   ```

---

## Configuration (Optional Environment Variables)

All services work out of the box with defaults, or can be overridden via env vars:

| Variable | Default | Used By |
| :--- | :--- | :--- |
| `POSTGRES_HOST` / `POSTGRES_PORT` | `127.0.0.1` / `5433` | Docker Compose, Rails |
| `POSTGRES_USER` / `POSTGRES_PASSWORD` / `POSTGRES_DB` | `tarkov` / `tarkov_dev_password` / `flea_market_development` | Docker Compose, Rails |
| `REDIS_URL` / `REDIS_ADDR` | `redis://127.0.0.1:6379/0` / `127.0.0.1:6379` | Rails, Go |
| `RAILS_API_URL` | `http://127.0.0.1:3000` | Go, Avalonia |
| `WS_ADDR` / `GO_WS_URL` | `:8080` / `ws://127.0.0.1:8080/ws` | Go, Avalonia |
| `SNIPER_THRESHOLD` | `0.80` (snipe listings `< 80%` of `base_price`) | Go |
| `TRADER_USERNAME` | `player_1` | Avalonia |
| `S3_BUCKET` / `AWS_REGION` | *(optional — falls back to local disk)* | Rails |
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` | *(optional — see `.env.example` for local RustFS S3)* | Rails |
| `S3_ENDPOINT` / `S3_FORCE_PATH_STYLE` | `http://127.0.0.1:9000` / `true` (for local RustFS S3) | Rails |
| `PROFILE_PICTURE_CACHE_TTL` | `3600` (seconds in Redis cache) | Rails |

---

## Running Tests & Verification

```bash
# Rails: unit, API integration, and 5-thread concurrent row-locking tests
cd market_core && bin/rails test

# Go: static checks + WebSocket Hub race detector tests
cd go-market-engine && go vet ./... && go test -race ./...

# .NET: compile C# and XAML bindings
cd MarketClient && dotnet build

# Headless 3-stack E2E smoke test (run while Rails :3000 & Go :8080 are up)
cd MarketClient && dotnet run -- --smoke-test
```

---

## Troubleshooting

- **`permission denied` on `/var/run/docker.sock`:** Log out and back in after `sudo usermod -aG docker "$USER"`, or prefix commands with `sudo docker compose ...`.
- **`bundle: command not found` on Ubuntu:** Ensure `GEM_HOME="$HOME/.gems"` and `"$HOME/.gems/bin"` are on your `PATH`, then run `gem install bundler`.
- **`pg` gem fails to compile:** Install `libpq-dev` (Ubuntu/Debian) or `brew install libpq` (macOS), then re-run `bundle install`.
- **Port conflict on `5433`, `6379`, `3000`, or `8080`:** Override via env vars (e.g., `POSTGRES_PORT=5434 docker compose up -d`).
