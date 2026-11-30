package main

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/redis/go-redis/v9"

	"tarkov-market/go-market-engine/internal/bots"
	"tarkov-market/go-market-engine/internal/config"
	"tarkov-market/go-market-engine/internal/hub"
	"tarkov-market/go-market-engine/internal/market"
	"tarkov-market/go-market-engine/internal/models"
	"tarkov-market/go-market-engine/internal/railsclient"
)

func main() {
	logger := slog.New(slog.NewTextHandler(os.Stdout, &slog.HandlerOptions{
		Level: slog.LevelInfo,
	}))

	cfg := config.Load()

	// Context canceled automatically on Ctrl+C (SIGINT) or SIGTERM
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	// 1. Connect to Redis
	rdb := redis.NewClient(&redis.Options{
		Addr: cfg.RedisAddr,
	})
	defer rdb.Close()

	if err := rdb.Ping(ctx).Err(); err != nil {
		logger.Error("failed connecting to Redis", "addr", cfg.RedisAddr, "error", err)
		os.Exit(1)
	}
	logger.Info("connected to Redis", "addr", cfg.RedisAddr)

	// 2. Connect to Rails API (with brief startup retry in case Rails is still booting)
	rails := railsclient.New(cfg.RailsAPIURL)
	items, botList, listings, err := bootstrapFromRails(ctx, rails, logger)
	if err != nil {
		logger.Error("failed bootstrapping from Rails API", "url", cfg.RailsAPIURL, "error", err)
		os.Exit(1)
	}
	logger.Info("bootstrapped market state from Rails",
		"items", len(items),
		"bots", len(botList),
		"active_listings", len(listings),
	)

	// 3. Start WebSocket Hub
	wsHub := hub.New(logger)
	go wsHub.Run(ctx)

	// 4. Create Redis Pub/Sub Subscriber and prime lowest-price tracker
	subscriber := market.NewSubscriber(rdb, wsHub, rails, logger)
	subscriber.SeedInitialLowestPrices(listings)

	// 5. Spawn autonomous bot goroutines (registers Sniper channels BEFORE subscribing)
	botManager := bots.NewManager(cfg, rails, subscriber, logger)
	botManager.Start(ctx, botList, items)

	// 6. Start Redis Pub/Sub listener goroutine
	go func() {
		if err := subscriber.Run(ctx); err != nil && ctx.Err() == nil {
			logger.Error("redis subscriber stopped unexpectedly", "error", err)
			stop()
		}
	}()

	// 7. Start HTTP + WebSocket Server
	mux := http.NewServeMux()
	mux.HandleFunc("/ws", wsHub.ServeWS)
	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"status":     "ok",
			"ws_clients": wsHub.ClientCount(),
			"stats":      botManager.Stats.Snapshot(),
		})
	})

	srv := &http.Server{
		Addr:              cfg.WSAddr,
		Handler:           mux,
		ReadHeaderTimeout: 5 * time.Second,
	}

	go func() {
		logger.Info("go-market-engine listening", "ws_url", "ws://127.0.0.1"+cfg.WSAddr+"/ws")
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("http server error", "error", err)
			stop()
		}
	}()

	// Block until SIGINT/SIGTERM
	<-ctx.Done()
	logger.Info("shutting down go-market-engine gracefully...")

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutdownCtx)
	botManager.Wait()
	logger.Info("shutdown complete", "stats", botManager.Stats.Snapshot())
}

func bootstrapFromRails(
	ctx context.Context,
	rails *railsclient.Client,
	logger *slog.Logger,
) ([]models.Item, []models.Bot, []models.Listing, error) {
	var lastErr error
	for attempt := 1; attempt <= 10; attempt++ {
		items, err1 := rails.GetItems(ctx)
		botList, err2 := rails.GetBots(ctx)
		listings, err3 := rails.GetListings(ctx, 0, 200)
		if err1 == nil && err2 == nil && err3 == nil {
			return items, botList, listings, nil
		}

		lastErr = errors.Join(err1, err2, err3)
		logger.Warn("waiting for Rails API...", "attempt", attempt, "error", lastErr)

		select {
		case <-ctx.Done():
			return nil, nil, nil, ctx.Err()
		case <-time.After(1 * time.Second):
		}
	}
	return nil, nil, nil, lastErr
}
