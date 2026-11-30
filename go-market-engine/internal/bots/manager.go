package bots

import (
	"context"
	"log/slog"
	"math/rand/v2"
	"sync"
	"sync/atomic"
	"time"

	"tarkov-market/go-market-engine/internal/config"
	"tarkov-market/go-market-engine/internal/market"
	"tarkov-market/go-market-engine/internal/models"
	"tarkov-market/go-market-engine/internal/railsclient"
)

type Stats struct {
	ActiveBots      atomic.Int64
	ListingsCreated atomic.Int64
	SnipesWon       atomic.Int64
	SnipesLost      atomic.Int64
	HoarderBuys     atomic.Int64
}

type StatsSnapshot struct {
	ActiveBots      int64 `json:"active_bots"`
	ListingsCreated int64 `json:"listings_created"`
	SnipesWon       int64 `json:"snipes_won"`
	SnipesLost      int64 `json:"snipes_lost"`
	HoarderBuys     int64 `json:"hoarder_buys"`
}

func (s *Stats) Snapshot() StatsSnapshot {
	return StatsSnapshot{
		ActiveBots:      s.ActiveBots.Load(),
		ListingsCreated: s.ListingsCreated.Load(),
		SnipesWon:       s.SnipesWon.Load(),
		SnipesLost:      s.SnipesLost.Load(),
		HoarderBuys:     s.HoarderBuys.Load(),
	}
}

// Manager orchestrates all autonomous trading bot goroutines and periodic restocking.
type Manager struct {
	cfg        config.Config
	rails      *railsclient.Client
	subscriber *market.Subscriber
	logger     *slog.Logger
	wg         sync.WaitGroup
	Stats      Stats
}

func NewManager(cfg config.Config, rails *railsclient.Client, subscriber *market.Subscriber, logger *slog.Logger) *Manager {
	return &Manager{
		cfg:        cfg,
		rails:      rails,
		subscriber: subscriber,
		logger:     logger,
	}
}

// Start spawns one independent goroutine per bot based on its personality,
// plus a background restock goroutine so supply never dries up during long runs.
func (m *Manager) Start(ctx context.Context, bots []models.Bot, items []models.Item) {
	if len(items) == 0 {
		m.logger.Warn("no items available in catalog; skipping bot startup")
		return
	}

	var undercutters, snipers, hoarders int

	for _, bot := range bots {
		m.wg.Add(1)
		switch bot.BotPersonality {
		case "undercutter":
			undercutters++
			go m.runUndercutter(ctx, bot, items)
		case "sniper":
			snipers++
			ch := m.subscriber.SubscribeSnipers(64)
			go m.runSniper(ctx, bot, ch)
		default: // "hoarder"
			hoarders++
			go m.runHoarder(ctx, bot, items)
		}
	}

	m.Stats.ActiveBots.Store(int64(len(bots)))
	m.logger.Info("spawned autonomous market bots",
		"total", len(bots),
		"undercutters", undercutters,
		"snipers", snipers,
		"hoarders", hoarders,
	)

	// Periodic restocker keeps bot liquidity/stock healthy during extended sessions
	m.wg.Add(1)
	go m.runRestocker(ctx)
}

func (m *Manager) runRestocker(ctx context.Context) {
	defer m.wg.Done()
	ticker := time.NewTicker(m.cfg.RestockInterval)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if err := m.rails.RestockBots(ctx); err != nil && ctx.Err() == nil {
				m.logger.Warn("bot restock failed", "error", err)
			}
		}
	}
}

// Wait blocks until all bot goroutines have exited cleanly after ctx cancellation.
func (m *Manager) Wait() {
	m.wg.Wait()
}

func sleepCtx(ctx context.Context, d time.Duration) bool {
	timer := time.NewTimer(d)
	defer timer.Stop()

	select {
	case <-ctx.Done():
		return false
	case <-timer.C:
		return true
	}
}

func randomDuration(minD, maxD time.Duration) time.Duration {
	if maxD <= minD {
		return minD
	}
	return minD + time.Duration(rand.Int64N(int64(maxD-minD)))
}
