# Tarkov-Style Flea Market Simulator ("Ultimate Frankenstein" Stack)

A simulated *Escape from Tarkov*-style Flea Market where 30 autonomous trading bots undercut prices, snipe underpriced deals, and keep market liquidity moving in real time while you trade from a dark-mode desktop client.

## Architecture

| Service | Tech Stack | Role |
| :--- | :--- | :--- |
| **`market_core/`** | Ruby on Rails 8.1 (API-only) | Economy source of truth: accounts, stash, dynamic Tarkov fee curve, atomic purchases (`SELECT ... FOR UPDATE`), REST API, Redis event publishing |
| **`go-market-engine/`** | Go 1.26 (Goroutines + `gorilla/websocket`) | 30 concurrent bot goroutines (12 Undercutters, 8 Snipers, 10 Hoarders), Redis Pub/Sub listener, real-time WebSocket broadcaster (`ws://127.0.0.1:8080/ws`) |
| **`MarketClient/`** | .NET 10 + C# + Avalonia UI 12 (MVVM) | Cross-platform dark-mode trading terminal: Browse Market, My Stash / Sell (with live Rails fee preview), and Live Activity Log |
| **`docker-compose.yml`** | PostgreSQL 16 + Redis 7 | Shared relational store (port `5433` by default) and Pub/Sub event bus (port `6379`) |

## Quick Start

### 1. Start PostgreSQL & Redis
```bash
docker compose up -d
```

### 2. Setup Rails Database & Seed Data
```bash
cd market_core
bundle install
bin/rails db:prepare db:seed
```

### 3. Run the Full Stack
From the repository root:
```bash
./start_market.sh
```

Or run each service in its own terminal:
```bash
# Terminal 1 — Rails API (:3000)
cd market_core && bin/rails server

# Terminal 2 — Go 30-Bot Engine & WebSocket Hub (:8080)
cd go-market-engine && go run ./cmd/server

# Terminal 3 — Avalonia Desktop Terminal
cd MarketClient && dotnet run
```

## Running Tests

```bash
# Rails unit, API integration, and 5-thread concurrency locking tests
cd market_core && bin/rails test

# Go WebSocket Hub tests with race detector
cd go-market-engine && go test -race ./...

# .NET Avalonia build (compiled XAML bindings)
cd MarketClient && dotnet build
```
