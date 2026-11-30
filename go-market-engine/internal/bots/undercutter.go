package bots

import (
	"context"
	"errors"
	"math"
	"math/rand/v2"
	"time"

	"tarkov-market/go-market-engine/internal/models"
	"tarkov-market/go-market-engine/internal/railsclient"
)

// runUndercutter periodically checks the lowest active listing for a random item
// and undercuts it by 1-5%. Occasionally (12%) it panic-dumps below 80% of base_price
// so Snipers have realistic deals to fight over.
func (m *Manager) runUndercutter(ctx context.Context, bot models.Bot, items []models.Item) {
	defer m.wg.Done()

	// Initial random stagger so all undercutters don't fire on the exact same millisecond
	if !sleepCtx(ctx, randomDuration(300*time.Millisecond, m.cfg.UndercutTickMax)) {
		return
	}

	for {
		item := items[rand.IntN(len(items))]
		m.undercutItem(ctx, bot, item)

		if !sleepCtx(ctx, randomDuration(m.cfg.UndercutTickMin, m.cfg.UndercutTickMax)) {
			return
		}
	}
}

func (m *Manager) undercutItem(ctx context.Context, bot models.Bot, item models.Item) {
	listings, err := m.rails.GetListings(ctx, item.ID, 3)
	if err != nil {
		if ctx.Err() == nil {
			m.logger.Debug("undercutter failed fetching listings", "bot", bot.Username, "error", err)
		}
		return
	}

	// Don't undercut yourself if you already hold the lowest price
	if len(listings) > 0 && listings[0].SellerUsername == bot.Username {
		return
	}

	var targetPrice int64
	isPanicDump := false

	floorThreshold := int64(math.Round(float64(item.BasePrice) * 0.74))

	switch {
	case len(listings) == 0 || listings[0].PricePerUnit <= floorThreshold:
		// Mean reversion: relist near 96%-112% of base_price when supply is depleted or too cheap
		factor := 0.96 + rand.Float64()*0.16
		targetPrice = max(int64(math.Round(float64(item.BasePrice)*factor)), 1)

	case rand.Float64() < 0.12:
		// Occasional fat-finger / panic dump below 80% of base_price -> triggers Sniper race!
		isPanicDump = true
		factor := 0.66 + rand.Float64()*0.13 // 66% - 79% of base_price
		targetPrice = max(int64(math.Round(float64(item.BasePrice)*factor)), 1)

	default:
		// Standard Undercutter: 1% to 5% cheaper than current lowest active listing
		undercutPct := 0.01 + rand.Float64()*0.04
		candidate := int64(math.Round(float64(listings[0].PricePerUnit) * (1.0 - undercutPct)))
		if candidate >= listings[0].PricePerUnit {
			candidate = listings[0].PricePerUnit - 1
		}
		targetPrice = max(candidate, 1)
	}

	qty := 1 + rand.IntN(2) // list 1-2 units

	resp, err := m.rails.CreateListing(ctx, bot.Username, models.CreateListingRequest{
		ItemID:       item.ID,
		PricePerUnit: targetPrice,
		Quantity:     qty,
	})
	if err != nil {
		var apiErr *railsclient.APIError
		if errors.As(err, &apiErr) && apiErr.StatusCode == 422 {
			// Normal when a bot temporarily runs low on a specific item before next restock
			return
		}
		if ctx.Err() == nil {
			m.logger.Warn("undercutter listing failed", "bot", bot.Username, "item", item.Name, "error", err)
		}
		return
	}

	m.Stats.ListingsCreated.Add(1)
	if isPanicDump {
		m.logger.Info("PANIC DUMP listed (below sniper threshold)",
			"bot", bot.Username,
			"item", item.Name,
			"price", resp.Listing.PricePerUnit,
			"base_price", item.BasePrice,
			"qty", qty,
		)
	} else {
		m.logger.Info("undercut listed",
			"bot", bot.Username,
			"item", item.Name,
			"price", resp.Listing.PricePerUnit,
			"qty", qty,
		)
	}
}
