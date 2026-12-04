# k6 Load & Stress Testing

Load and stress tests for the Tarkov-Style Flea Market Simulator (`market_core` Rails API).

## Prerequisites

1. Start PostgreSQL & Redis:
   ```powershell
   docker compose up -d
   ```
2. Start `market_core` on `http://127.0.0.1:3000`:
   ```powershell
   cd market_core
   bundle exec rails server -p 3000 -b 127.0.0.1
   ```
3. (Optional) Start `go-market-engine` on `http://127.0.0.1:8080` if you want bots actively competing during tests.

## Running Tests

### Smoke Test (quick verification: 2 VUs, 20s)
```powershell
k6 run -e K6_PROFILE=smoke k6/stress-tests/script.js
```

### Load Test (steady 15 VUs, 80s)
```powershell
k6 run -e K6_PROFILE=load k6/stress-tests/script.js
```

### Stress Test (default: ramps up to 60 VUs)
```powershell
k6 run k6/stress-tests/script.js
```

### Spike Test (sudden burst to 80 VUs)
```powershell
k6 run -e K6_PROFILE=spike k6/stress-tests/script.js
```

### Enable Write / Purchase Race Simulation
By default, tests run read-heavy market browsing (`GET /api/listings`, `/api/stash`, `/api/listings/fee_preview`, `/api/transactions`). To also simulate concurrent `POST /api/listings/:id/buy` races:
```powershell
k6 run -e K6_PROFILE=load -e K6_ENABLE_WRITES=true k6/stress-tests/script.js
```

## Environment Variables

| Variable | Default | Description |
| :--- | :--- | :--- |
| `BASE_URL` | `http://127.0.0.1:3000` | Rails `market_core` API base URL |
| `K6_PROFILE` | `stress` | Load profile: `smoke`, `load`, `stress`, `spike` |
| `K6_USERNAME` | `player_1` | `X-Username` header / session user |
| `K6_ENABLE_WRITES` | `false` | Set `true` to enable `POST /api/listings/:id/buy` race attempts |
