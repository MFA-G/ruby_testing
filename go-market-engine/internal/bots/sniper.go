package bots

import (
	"context"
	"errors"
	"math"
	"time"

	"tarkov-market/go-market-engine/internal/models"
	"tarkov-market/go-market-engine/internal/railsclient"
)

// runSniper listens reactively on its dedicated Redis listing_created fan-out channel
// and races to buy any listing priced below SniperThreshold (default 80%) of base_price.
func (m *Manager) runSniper(ctx context.Context, bot models.Bot, events <-chan models.ListingCreatedEvent) {
	defer m.wg.Done()

	for {
		select {
		case <-ctx.Done():
			return

		case ev, ok := <-events:
			if !ok {
				return
			}
			m.evaluateSnipe(ctx, bot, ev)
		}
	}
}

func (m *Manager) evaluateSnipe(ctx context.Context, bot models.Bot, ev models.ListingCreatedEvent) {
	if ev.SellerUsername == bot.Username || ev.BasePrice <= 0 {
		return
	}

	ratio := float64(ev.PricePerUnit) / float64(ev.BasePrice)
	if ratio >= m.cfg.SniperThreshold {
		return
	}

	// Simulate realistic network/reaction jitter (5-45ms) so different snipers
	// compete fairly against PostgreSQL's SELECT ... FOR UPDATE lock.
	if !sleepCtx(ctx, randomDuration(5*time.Millisecond, 45*time.Millisecond)) {
		return
	}

	resp, err := m.rails.BuyListing(ctx, bot.Username, ev.ListingID, 0)
	if err != nil {
		var apiErr *railsclient.APIError
		if errors.As(err, &apiErr) && apiErr.StatusCode == 409 {
			// Another sniper (or the player!) won the PostgreSQL row lock first
			m.Stats.SnipesLost.Add(1)
			m.logger.Debug("snipe lost (already sold)",
				"bot", bot.Username,
				"listing_id", ev.ListingID,
				"item", ev.ItemName,
			)
			return
		}
		if ctx.Err() == nil {
			m.logger.Debug("snipe attempt failed", "bot", bot.Username, "listing_id", ev.ListingID, "error", err)
		}
		return
	}

	m.Stats.SnipesWon.Add(1)
	discountPct := math.Round((1.0-ratio)*1000) / 10.0
	m.logger.Info("SNIPE WON",
		"bot", bot.Username,
		"item", ev.ItemName,
		"price", ev.PricePerUnit,
		"discount_pct", discountPct,
		"total_paid", resp.Transaction.TotalPrice,
	)
}
