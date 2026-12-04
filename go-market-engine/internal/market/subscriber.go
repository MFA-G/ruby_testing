package market

import (
	"context"
	"encoding/json"
	"log/slog"
	"math"
	"sync"
	"time"

	"github.com/redis/go-redis/v9"

	"tarkov-market/go-market-engine/internal/hub"
	"tarkov-market/go-market-engine/internal/models"
	"tarkov-market/go-market-engine/internal/railsclient"
)

const (
	ChannelListingCreated   = "listing_created"
	ChannelListingSold      = "listing_sold"
	ChannelListingUpdated   = "listing_updated"
	ChannelListingCancelled = "listing_cancelled"
	ChannelDropClaimed      = "drop_claimed"
)

// Subscriber bridges Redis Pub/Sub (from Rails) to:
//  1. The WebSocket Hub (broadcasting NEW_LISTING, ITEM_SOLD, and PRICE_UPDATE)
//  2. Registered Sniper bot channels (instant deal alerts with zero DB polling)
type Subscriber struct {
	rdb         *redis.Client
	wsHub       *hub.Hub
	rails       *railsclient.Client
	logger      *slog.Logger

	mu             sync.RWMutex
	lowestPrices   map[int64]int64
	sniperChannels []chan models.ListingCreatedEvent
}

func NewSubscriber(rdb *redis.Client, wsHub *hub.Hub, rails *railsclient.Client, logger *slog.Logger) *Subscriber {
	return &Subscriber{
		rdb:          rdb,
		wsHub:        wsHub,
		rails:        rails,
		logger:       logger,
		lowestPrices: make(map[int64]int64),
	}
}

// SubscribeSnipers returns a buffered read-only channel that receives every
// NEW_LISTING event published by Rails. Each Sniper goroutine calls this once.
func (s *Subscriber) SubscribeSnipers(bufferSize int) <-chan models.ListingCreatedEvent {
	ch := make(chan models.ListingCreatedEvent, bufferSize)
	s.mu.Lock()
	s.sniperChannels = append(s.sniperChannels, ch)
	s.mu.Unlock()
	return ch
}

// SeedInitialLowestPrices primes the in-memory price floor map from active Rails listings
// so the very first undercut immediately emits an accurate PRICE_UPDATE delta.
func (s *Subscriber) SeedInitialLowestPrices(listings []models.Listing) {
	s.mu.Lock()
	defer s.mu.Unlock()

	for _, l := range listings {
		prev, exists := s.lowestPrices[l.ItemID]
		if !exists || l.PricePerUnit < prev {
			s.lowestPrices[l.ItemID] = l.PricePerUnit
		}
	}
}

// Run subscribes to Redis Pub/Sub and processes events until ctx is canceled.
func (s *Subscriber) Run(ctx context.Context) error {
	pubsub := s.rdb.Subscribe(ctx, ChannelListingCreated, ChannelListingSold, ChannelListingUpdated, ChannelListingCancelled, ChannelDropClaimed)
	defer pubsub.Close()

	// Wait for Redis subscription confirmation
	if _, err := pubsub.Receive(ctx); err != nil {
		return err
	}
	s.logger.Info("subscribed to redis pub/sub channels", "channels", []string{
		ChannelListingCreated,
		ChannelListingSold,
		ChannelListingUpdated,
		ChannelListingCancelled,
		ChannelDropClaimed,
	})

	msgCh := pubsub.Channel()
	for {
		select {
		case <-ctx.Done():
			s.closeSniperChannels()
			return nil

		case msg, ok := <-msgCh:
			if !ok {
				s.closeSniperChannels()
				return nil
			}
			s.handleMessage(ctx, msg)
		}
	}
}

func (s *Subscriber) handleMessage(ctx context.Context, msg *redis.Message) {
	switch msg.Channel {
	case ChannelListingCreated:
		var ev models.ListingCreatedEvent
		if err := json.Unmarshal([]byte(msg.Payload), &ev); err != nil {
			s.logger.Error("invalid listing_created payload", "error", err)
			return
		}

		// 1. Broadcast raw NEW_LISTING frame to desktop clients
		s.wsHub.BroadcastJSON(ev)

		// 2. Fan out immediately to all Sniper bot goroutines
		s.fanOutToSnipers(ev)

		// 3. Emit PRICE_UPDATE if this listing sets a new lowest floor price
		s.maybeEmitLowerFloor(ev)

	case ChannelListingSold:
		var ev models.ListingSoldEvent
		if err := json.Unmarshal([]byte(msg.Payload), &ev); err != nil {
			s.logger.Error("invalid listing_sold payload", "error", err)
			return
		}

		// 1. Broadcast ITEM_SOLD to desktop clients
		s.wsHub.BroadcastJSON(ev)

		// 2. If the floor listing sold out, refresh the next lowest active price asynchronously
		if ev.ListingStatus == "sold" {
			go s.refreshFloorAfterRemoval(ctx, ev.ItemID, ev.ItemName, ev.Category, ev.BasePrice, ev.PricePerUnit)
		}

	case ChannelListingUpdated:
		var ev models.ListingUpdatedEvent
		if err := json.Unmarshal([]byte(msg.Payload), &ev); err != nil {
			s.logger.Error("invalid listing_updated payload", "error", err)
			return
		}

		s.wsHub.BroadcastJSON(ev)

		if ev.PricePerUnit < ev.PreviousPrice {
			s.maybeEmitLowerFloor(models.ListingCreatedEvent{
				ItemID:       ev.ItemID,
				ItemName:     ev.ItemName,
				Category:     ev.Category,
				BasePrice:    ev.BasePrice,
				PricePerUnit: ev.PricePerUnit,
			})
		} else if ev.PricePerUnit > ev.PreviousPrice {
			go s.refreshFloorAfterRemoval(ctx, ev.ItemID, ev.ItemName, ev.Category, ev.BasePrice, ev.PreviousPrice)
		}

	case ChannelListingCancelled:
		var ev models.ListingCancelledEvent
		if err := json.Unmarshal([]byte(msg.Payload), &ev); err != nil {
			s.logger.Error("invalid listing_cancelled payload", "error", err)
			return
		}

		s.wsHub.BroadcastJSON(ev)
		go s.refreshFloorAfterRemoval(ctx, ev.ItemID, ev.ItemName, ev.Category, ev.BasePrice, ev.PricePerUnit)

	case ChannelDropClaimed:
		var ev models.DropClaimedEvent
		if err := json.Unmarshal([]byte(msg.Payload), &ev); err != nil {
			s.logger.Error("invalid drop_claimed payload", "error", err)
			return
		}

		s.wsHub.BroadcastJSON(ev)
	}
}

func (s *Subscriber) fanOutToSnipers(ev models.ListingCreatedEvent) {
	s.mu.RLock()
	defer s.mu.RUnlock()

	for _, ch := range s.sniperChannels {
		select {
		case ch <- ev:
		default:
			// Sniper is currently busy racing another buy; don't stall Redis intake.
		}
	}
}

func (s *Subscriber) maybeEmitLowerFloor(ev models.ListingCreatedEvent) {
	s.mu.Lock()
	prev, exists := s.lowestPrices[ev.ItemID]
	if !exists {
		s.lowestPrices[ev.ItemID] = ev.PricePerUnit
		s.mu.Unlock()
		return
	}

	if ev.PricePerUnit >= prev {
		s.mu.Unlock()
		return
	}

	s.lowestPrices[ev.ItemID] = ev.PricePerUnit
	s.mu.Unlock()

	s.broadcastPriceUpdate(ev.ItemID, ev.ItemName, ev.Category, ev.BasePrice, prev, ev.PricePerUnit)
}

func (s *Subscriber) refreshFloorAfterRemoval(parentCtx context.Context, itemID int64, itemName, category string, basePrice, removedPrice int64) {
	s.mu.RLock()
	prev, exists := s.lowestPrices[itemID]
	s.mu.RUnlock()

	// Only re-query Rails if the removed/raised listing was at or below the current tracked floor
	if exists && removedPrice > prev {
		return
	}

	ctx, cancel := context.WithTimeout(parentCtx, 3*time.Second)
	defer cancel()

	listings, err := s.rails.GetListings(ctx, itemID, 1)
	if err != nil || len(listings) == 0 {
		return
	}

	newFloor := listings[0].PricePerUnit

	s.mu.Lock()
	oldFloor := s.lowestPrices[itemID]
	if oldFloor == newFloor {
		s.mu.Unlock()
		return
	}
	s.lowestPrices[itemID] = newFloor
	s.mu.Unlock()

	if oldFloor > 0 {
		s.broadcastPriceUpdate(itemID, itemName, category, basePrice, oldFloor, newFloor)
	}
}

func (s *Subscriber) broadcastPriceUpdate(itemID int64, itemName, category string, basePrice, prev, next int64) {
	if prev <= 0 || prev == next {
		return
	}
	delta := math.Round((float64(next-prev)/float64(prev))*10000) / 100.0

	s.wsHub.BroadcastJSON(models.PriceUpdateEvent{
		Event:         "PRICE_UPDATE",
		ItemID:        itemID,
		ItemName:      itemName,
		Category:      category,
		BasePrice:     basePrice,
		PreviousPrice: prev,
		NewPrice:      next,
		DeltaPercent:  delta,
		Timestamp:     time.Now().UTC().Format(time.RFC3339),
	})
}

func (s *Subscriber) closeSniperChannels() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, ch := range s.sniperChannels {
		close(ch)
	}
	s.sniperChannels = nil
}
