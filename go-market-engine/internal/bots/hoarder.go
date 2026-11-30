package bots

import (
	"context"
	"errors"
	"math/rand/v2"
	"time"

	"tarkov-market/go-market-engine/internal/models"
	"tarkov-market/go-market-engine/internal/railsclient"
)

// runHoarder periodically buys affordable active listings to keep market supply moving
// and create upward price pressure whenever cheap listings clear out.
func (m *Manager) runHoarder(ctx context.Context, bot models.Bot, items []models.Item) {
	defer m.wg.Done()

	if !sleepCtx(ctx, randomDuration(500*time.Millisecond, m.cfg.HoarderTickMax)) {
		return
	}

	for {
		item := items[rand.IntN(len(items))]
		m.buyRandomDeal(ctx, bot, item)

		if !sleepCtx(ctx, randomDuration(m.cfg.HoarderTickMin, m.cfg.HoarderTickMax)) {
			return
		}
	}
}

func (m *Manager) buyRandomDeal(ctx context.Context, bot models.Bot, item models.Item) {
	listings, err := m.rails.GetListings(ctx, item.ID, 5)
	if err != nil || len(listings) == 0 {
		return
	}

	maxWillingPrice := int64(float64(item.BasePrice) * 1.25)

	var candidate *models.Listing
	for i := range listings {
		l := &listings[i]
		if l.SellerUsername == bot.Username {
			continue
		}
		if l.PricePerUnit <= maxWillingPrice {
			candidate = l
			break
		}
	}

	if candidate == nil {
		return
	}

	// Buy 1 unit (or full stack if qty == 1) to create realistic incremental demand
	buyQty := 1
	resp, err := m.rails.BuyListing(ctx, bot.Username, candidate.ID, buyQty)
	if err != nil {
		var apiErr *railsclient.APIError
		if errors.As(err, &apiErr) && (apiErr.StatusCode == 409 || apiErr.StatusCode == 422) {
			return
		}
		if ctx.Err() == nil {
			m.logger.Debug("hoarder buy failed", "bot", bot.Username, "listing_id", candidate.ID, "error", err)
		}
		return
	}

	m.Stats.HoarderBuys.Add(1)
	m.logger.Info("hoarder bought item",
		"bot", bot.Username,
		"item", candidate.ItemName,
		"price", candidate.PricePerUnit,
		"qty", resp.Transaction.Quantity,
		"seller", candidate.SellerUsername,
	)
}
