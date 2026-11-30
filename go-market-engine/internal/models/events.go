package models

// --- Rails REST API DTOs ---

type Item struct {
	ID             int64  `json:"id"`
	Name           string `json:"name"`
	Category       string `json:"category"`
	BasePrice      int64  `json:"base_price"`
	Rarity         string `json:"rarity"`
	IconIdentifier string `json:"icon_identifier"`
}

type ItemsResponse struct {
	Categories []string `json:"categories"`
	Items      []Item   `json:"items"`
}

type Bot struct {
	ID               int64   `json:"id"`
	Username         string  `json:"username"`
	BotPersonality   string  `json:"bot_personality"`
	Roubles          int64   `json:"roubles"`
	TraderReputation float64 `json:"trader_reputation"`
}

type BotsResponse struct {
	Count int   `json:"count"`
	Bots  []Bot `json:"bots"`
}

type Listing struct {
	ID             int64  `json:"id"`
	ItemID         int64  `json:"item_id"`
	ItemName       string `json:"item_name"`
	Category       string `json:"category"`
	Rarity         string `json:"rarity"`
	IconIdentifier string `json:"icon_identifier"`
	BasePrice      int64  `json:"base_price"`
	SellerID       int64  `json:"seller_id"`
	SellerUsername string `json:"seller_username"`
	SellerIsBot    bool   `json:"seller_is_bot"`
	PricePerUnit   int64  `json:"price_per_unit"`
	Quantity       int    `json:"quantity"`
	FeePaid        int64  `json:"fee_paid"`
	Status         string `json:"status"`
	ExpiresAt      string `json:"expires_at"`
	CreatedAt      string `json:"created_at"`
}

type ListingsResponse struct {
	Count    int       `json:"count"`
	Listings []Listing `json:"listings"`
}

type CreateListingRequest struct {
	ItemID       int64 `json:"item_id"`
	PricePerUnit int64 `json:"price_per_unit"`
	Quantity     int   `json:"quantity"`
}

type CreateListingResponse struct {
	Listing       Listing `json:"listing"`
	SellerRoubles int64   `json:"seller_roubles"`
}

type BuyListingRequest struct {
	Quantity int `json:"quantity,omitempty"`
}

type Transaction struct {
	ID             int64  `json:"id"`
	ListingID      int64  `json:"listing_id"`
	ItemID         int64  `json:"item_id"`
	ItemName       string `json:"item_name"`
	BuyerID        int64  `json:"buyer_id"`
	BuyerUsername  string `json:"buyer_username"`
	SellerID       int64  `json:"seller_id"`
	SellerUsername string `json:"seller_username"`
	Quantity       int    `json:"quantity"`
	TotalPrice     int64  `json:"total_price"`
	FeePaid        int64  `json:"fee_paid"`
	Timestamp      string `json:"timestamp"`
}

type BuyListingResponse struct {
	Transaction  Transaction `json:"transaction"`
	Listing      Listing     `json:"listing"`
	BuyerRoubles int64       `json:"buyer_roubles"`
}

// --- Real-time Redis Pub/Sub & WebSocket Broadcast Events ---

type ListingCreatedEvent struct {
	Event          string `json:"event"` // "NEW_LISTING"
	ListingID      int64  `json:"listing_id"`
	ItemID         int64  `json:"item_id"`
	ItemName       string `json:"item_name"`
	Category       string `json:"category"`
	BasePrice      int64  `json:"base_price"`
	PricePerUnit   int64  `json:"price_per_unit"`
	Quantity       int    `json:"quantity"`
	FeePaid        int64  `json:"fee_paid"`
	SellerID       int64  `json:"seller_id"`
	SellerUsername string `json:"seller_username"`
	ExpiresAt      string `json:"expires_at"`
	Timestamp      string `json:"timestamp"`
}

type ListingSoldEvent struct {
	Event             string `json:"event"` // "ITEM_SOLD"
	TransactionID     int64  `json:"transaction_id"`
	ListingID         int64  `json:"listing_id"`
	ItemID            int64  `json:"item_id"`
	ItemName          string `json:"item_name"`
	Category          string `json:"category"`
	BasePrice         int64  `json:"base_price"`
	PricePerUnit      int64  `json:"price_per_unit"`
	QuantitySold      int    `json:"quantity_sold"`
	RemainingQuantity int    `json:"remaining_quantity"`
	ListingStatus     string `json:"listing_status"`
	TotalPrice        int64  `json:"total_price"`
	FeePaid           int64  `json:"fee_paid"`
	BuyerID           int64  `json:"buyer_id"`
	BuyerUsername     string `json:"buyer_username"`
	SellerID          int64  `json:"seller_id"`
	SellerUsername    string `json:"seller_username"`
	Timestamp         string `json:"timestamp"`
}

// PriceUpdateEvent is emitted by the Go engine whenever an item's lowest active
// market price shifts, letting desktop clients highlight live price swings.
type PriceUpdateEvent struct {
	Event         string  `json:"event"` // "PRICE_UPDATE"
	ItemID        int64   `json:"item_id"`
	ItemName      string  `json:"item_name"`
	Category      string  `json:"category"`
	BasePrice     int64   `json:"base_price"`
	PreviousPrice int64   `json:"previous_price"`
	NewPrice      int64   `json:"new_price"`
	DeltaPercent  float64 `json:"delta_percent"`
	Timestamp     string  `json:"timestamp"`
}
