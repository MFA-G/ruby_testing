using System.Text.Json.Serialization;
using Avalonia.Media;

namespace MarketClient.Models;

public sealed class UserDto
{
    [JsonPropertyName("id")] public long Id { get; set; }
    [JsonPropertyName("username")] public string Username { get; set; } = "";
    [JsonPropertyName("roubles")] public long Roubles { get; set; }
    [JsonPropertyName("dollars")] public long Dollars { get; set; }
    [JsonPropertyName("euros")] public long Euros { get; set; }
    [JsonPropertyName("trader_reputation")] public double TraderReputation { get; set; }
    [JsonPropertyName("is_bot")] public bool IsBot { get; set; }
    [JsonPropertyName("profile_picture_url")] public string? ProfilePictureUrl { get; set; }
    [JsonPropertyName("profile_picture_storage")] public string? ProfilePictureStorage { get; set; }
}

public sealed class ItemDto
{
    [JsonPropertyName("id")] public long Id { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("category")] public string Category { get; set; } = "";
    [JsonPropertyName("base_price")] public long BasePrice { get; set; }
    [JsonPropertyName("rarity")] public string Rarity { get; set; } = "common";
    [JsonPropertyName("icon_identifier")] public string IconIdentifier { get; set; } = "";
}

public sealed class ItemsResponse
{
    [JsonPropertyName("categories")] public List<string> Categories { get; set; } = [];
    [JsonPropertyName("items")] public List<ItemDto> Items { get; set; } = [];
}

public sealed class ListingDto
{
    [JsonPropertyName("id")] public long Id { get; set; }
    [JsonPropertyName("item_id")] public long ItemId { get; set; }
    [JsonPropertyName("item_name")] public string ItemName { get; set; } = "";
    [JsonPropertyName("category")] public string Category { get; set; } = "";
    [JsonPropertyName("rarity")] public string Rarity { get; set; } = "common";
    [JsonPropertyName("icon_identifier")] public string IconIdentifier { get; set; } = "";
    [JsonPropertyName("base_price")] public long BasePrice { get; set; }
    [JsonPropertyName("seller_id")] public long SellerId { get; set; }
    [JsonPropertyName("seller_username")] public string SellerUsername { get; set; } = "";
    [JsonPropertyName("seller_is_bot")] public bool SellerIsBot { get; set; }
    [JsonPropertyName("price_per_unit")] public long PricePerUnit { get; set; }
    [JsonPropertyName("quantity")] public int Quantity { get; set; }
    [JsonPropertyName("fee_paid")] public long FeePaid { get; set; }
    [JsonPropertyName("status")] public string Status { get; set; } = "active";
    [JsonPropertyName("expires_at")] public string ExpiresAt { get; set; } = "";
    [JsonPropertyName("created_at")] public string CreatedAt { get; set; } = "";

    [JsonIgnore] public long CurrentUserId { get; set; }

    // Computed display helpers for fast DataGrid rendering
    public string FormattedPrice => $"{PricePerUnit:N0} ₽";
    public string FormattedBasePrice => $"{BasePrice:N0} ₽";

    // DISABLED: Testing updated display methods to accomodate the new login feature.
    // public string SellerDisplay => SellerIsBot ? SellerUsername : $"{SellerUsername} (YOU)";

    public string SellerDisplay => !SellerIsBot && SellerId == CurrentUserId ? $"{SellerUsername} (YOU)" : SellerUsername;
    public double RatioToBase => BasePrice > 0 ? (double)PricePerUnit / BasePrice : 1.0;

    public string VsBaseDisplay
    {
        get
        {
            if (BasePrice <= 0) return "—";
            var pct = ((double)(PricePerUnit - BasePrice) / BasePrice) * 100.0;
            return pct >= 0 ? $"+{pct:F1}%" : $"{pct:F1}%";
        }
    }

    public IBrush DealBrush => RatioToBase < 0.80
        ? UiBrushes.Green
        : RatioToBase <= 1.02
            ? UiBrushes.Bone
            : UiBrushes.Red;

    public IBrush RarityBrush => Rarity.ToLowerInvariant() switch
    {
        "legendary" => UiBrushes.Amber,
        "epic" => UiBrushes.Purple,
        "rare" => UiBrushes.Blue,
        "uncommon" => UiBrushes.Green,
        _ => UiBrushes.Muted
    };
}

public sealed class ListingsResponse
{
    [JsonPropertyName("count")] public int Count { get; set; }
    [JsonPropertyName("listings")] public List<ListingDto> Listings { get; set; } = [];
}

public sealed class StashItemDto
{
    [JsonPropertyName("id")] public long Id { get; set; }
    [JsonPropertyName("item_id")] public long ItemId { get; set; }
    [JsonPropertyName("item_name")] public string ItemName { get; set; } = "";
    [JsonPropertyName("category")] public string Category { get; set; } = "";
    [JsonPropertyName("base_price")] public long BasePrice { get; set; }
    [JsonPropertyName("rarity")] public string Rarity { get; set; } = "common";
    [JsonPropertyName("icon_identifier")] public string IconIdentifier { get; set; } = "";
    [JsonPropertyName("quantity")] public int Quantity { get; set; }
    [JsonPropertyName("found_in_raid")] public bool FoundInRaid { get; set; }

    public string FormattedBasePrice => $"{BasePrice:N0} ₽";
    public string FirBadge => FoundInRaid ? "✓ FIR" : "FLEA";
    public IBrush FirBrush => FoundInRaid ? UiBrushes.Amber : UiBrushes.Muted;
}

public sealed class StashResponse
{
    [JsonPropertyName("user")] public UserDto User { get; set; } = new();
    [JsonPropertyName("stash_items")] public List<StashItemDto> StashItems { get; set; } = [];
    [JsonPropertyName("active_listings")] public List<ListingDto> ActiveListings { get; set; } = [];
}

public sealed class FeePreviewResponse
{
    [JsonPropertyName("item_id")] public long ItemId { get; set; }
    [JsonPropertyName("item_name")] public string ItemName { get; set; } = "";
    [JsonPropertyName("base_price")] public long BasePrice { get; set; }
    [JsonPropertyName("price_per_unit")] public long PricePerUnit { get; set; }
    [JsonPropertyName("quantity")] public int Quantity { get; set; }
    [JsonPropertyName("fee")] public long Fee { get; set; }
    [JsonPropertyName("trader_reputation")] public double TraderReputation { get; set; }
    [JsonPropertyName("can_afford")] public bool CanAfford { get; set; }
}

public sealed class TransactionDto
{
    [JsonPropertyName("id")] public long Id { get; set; }
    [JsonPropertyName("listing_id")] public long ListingId { get; set; }
    [JsonPropertyName("item_id")] public long ItemId { get; set; }
    [JsonPropertyName("item_name")] public string ItemName { get; set; } = "";
    [JsonPropertyName("buyer_id")] public long BuyerId { get; set; }
    [JsonPropertyName("buyer_username")] public string BuyerUsername { get; set; } = "";
    [JsonPropertyName("seller_id")] public long SellerId { get; set; }
    [JsonPropertyName("seller_username")] public string SellerUsername { get; set; } = "";
    [JsonPropertyName("quantity")] public int Quantity { get; set; }
    [JsonPropertyName("total_price")] public long TotalPrice { get; set; }
    [JsonPropertyName("fee_paid")] public long FeePaid { get; set; }
    [JsonPropertyName("timestamp")] public string Timestamp { get; set; } = "";
}

public sealed class TransactionsResponse
{
    [JsonPropertyName("count")] public int Count { get; set; }
    [JsonPropertyName("transactions")] public List<TransactionDto> Transactions { get; set; } = [];
}

public sealed class CreateListingResponse
{
    [JsonPropertyName("listing")] public ListingDto Listing { get; set; } = new();
    [JsonPropertyName("seller_roubles")] public long SellerRoubles { get; set; }
}

public sealed class UpdateListingResponse
{
    [JsonPropertyName("listing")] public ListingDto Listing { get; set; } = new();
    [JsonPropertyName("previous_price")] public long PreviousPrice { get; set; }
    [JsonPropertyName("previous_quantity")] public int PreviousQuantity { get; set; }
    [JsonPropertyName("fee_delta")] public long FeeDelta { get; set; }
    [JsonPropertyName("seller_roubles")] public long SellerRoubles { get; set; }
}

public sealed class CancelListingResponse
{
    [JsonPropertyName("listing")] public ListingDto Listing { get; set; } = new();
    [JsonPropertyName("cancelled_quantity")] public int CancelledQuantity { get; set; }
    [JsonPropertyName("cancellation_fee")] public long CancellationFee { get; set; }
    [JsonPropertyName("fee_refund")] public long FeeRefund { get; set; }
    [JsonPropertyName("seller_roubles")] public long SellerRoubles { get; set; }
}

public sealed class BuyListingResponse
{
    [JsonPropertyName("transaction")] public TransactionDto Transaction { get; set; } = new();
    [JsonPropertyName("listing")] public ListingDto Listing { get; set; } = new();
    [JsonPropertyName("buyer_roubles")] public long BuyerRoubles { get; set; }
}

public sealed class ApiErrorResponse
{
    [JsonPropertyName("error")] public string Error { get; set; } = "";
    [JsonPropertyName("message")] public string Message { get; set; } = "";
}

/// <summary>
/// Unified DTO for real-time WebSocket frames broadcast by go-market-engine:
/// NEW_LISTING, ITEM_SOLD, and PRICE_UPDATE.
/// </summary>
public sealed class MarketEventDto
{
    [JsonPropertyName("event")] public string Event { get; set; } = "";
    [JsonPropertyName("listing_id")] public long ListingId { get; set; }
    [JsonPropertyName("item_id")] public long ItemId { get; set; }
    [JsonPropertyName("item_name")] public string ItemName { get; set; } = "";
    [JsonPropertyName("category")] public string Category { get; set; } = "";
    [JsonPropertyName("base_price")] public long BasePrice { get; set; }
    [JsonPropertyName("price_per_unit")] public long PricePerUnit { get; set; }
    [JsonPropertyName("quantity")] public int Quantity { get; set; }
    [JsonPropertyName("quantity_sold")] public int QuantitySold { get; set; }
    [JsonPropertyName("remaining_quantity")] public int RemainingQuantity { get; set; }
    [JsonPropertyName("listing_status")] public string ListingStatus { get; set; } = "";
    [JsonPropertyName("total_price")] public long TotalPrice { get; set; }
    [JsonPropertyName("buyer_username")] public string BuyerUsername { get; set; } = "";
    [JsonPropertyName("seller_username")] public string SellerUsername { get; set; } = "";
    [JsonPropertyName("previous_price")] public long PreviousPrice { get; set; }
    [JsonPropertyName("new_price")] public long NewPrice { get; set; }
    [JsonPropertyName("delta_percent")] public double DeltaPercent { get; set; }
    [JsonPropertyName("fee_delta")] public long FeeDelta { get; set; }
    [JsonPropertyName("cancelled_quantity")] public int CancelledQuantity { get; set; }
    [JsonPropertyName("cancellation_fee")] public long CancellationFee { get; set; }
    [JsonPropertyName("fee_refund")] public long FeeRefund { get; set; }
    [JsonPropertyName("username")] public string Username { get; set; } = "";
    [JsonPropertyName("is_bot")] public bool IsBot { get; set; }
    [JsonPropertyName("drop_count")] public int DropCount { get; set; }
    [JsonPropertyName("items_summary")] public string ItemsSummary { get; set; } = "";
    [JsonPropertyName("timestamp")] public string Timestamp { get; set; } = "";
}

public sealed class ActivityLogEntry
{
    public string Time { get; init; } = "";
    public string Tag { get; init; } = "";
    public IBrush TagBrush { get; init; } = UiBrushes.Muted;
    public string Message { get; init; } = "";
    public IBrush MessageBrush { get; init; } = UiBrushes.Bone;
}

public sealed class LoginResponse
{
    [JsonPropertyName("user")] public UserDto User { get; set; } = new();
    [JsonPropertyName("created")] public bool Created { get; set; }
}

public sealed class UpdateAccountResponse
{
    [JsonPropertyName("user")] public UserDto User { get; set; } = new();
}

public sealed class DeleteAccountResponse
{
    [JsonPropertyName("deleted")] public bool Deleted { get; set; }
    [JsonPropertyName("username")] public string Username { get; set; } = "";
}

public sealed class DeleteProfilePictureResponse
{
    [JsonPropertyName("deleted")] public bool Deleted { get; set; }
    [JsonPropertyName("user")] public UserDto User { get; set; } = new();
}

public sealed class DropStatusDto
{
    [JsonPropertyName("drops_available")] public int DropsAvailable { get; set; }
    [JsonPropertyName("max_drops")] public int MaxDrops { get; set; }
    [JsonPropertyName("drops_per_day")] public int DropsPerDay { get; set; }
    [JsonPropertyName("max_stack_days")] public int MaxStackDays { get; set; }
    [JsonPropertyName("next_drop_at")] public string? NextDropAt { get; set; }
    [JsonPropertyName("seconds_until_next_drop")] public int SecondsUntilNextDrop { get; set; }
    [JsonPropertyName("server_time")] public string ServerTime { get; set; } = "";
}

public sealed class DropsResponse
{
    [JsonPropertyName("user")] public UserDto User { get; set; } = new();
    [JsonPropertyName("drops")] public DropStatusDto Drops { get; set; } = new();
}

public sealed class ClaimedDropItemDto
{
    [JsonPropertyName("item_id")] public long ItemId { get; set; }
    [JsonPropertyName("item_name")] public string ItemName { get; set; } = "";
    [JsonPropertyName("category")] public string Category { get; set; } = "";
    [JsonPropertyName("rarity")] public string Rarity { get; set; } = "common";
    [JsonPropertyName("base_price")] public long BasePrice { get; set; }
    [JsonPropertyName("icon_identifier")] public string IconIdentifier { get; set; } = "";
    [JsonPropertyName("quantity")] public int Quantity { get; set; }

    public string FormattedBasePrice => $"{BasePrice:N0} ₽";
    public string QuantityBadge => $"+{Quantity} FIR";
    public IBrush RarityBrush => Rarity.ToLowerInvariant() switch
    {
        "legendary" => UiBrushes.Amber,
        "epic" => UiBrushes.Purple,
        "rare" => UiBrushes.Blue,
        "uncommon" => UiBrushes.Green,
        _ => UiBrushes.Muted
    };
}

public sealed class ClaimDropsResponse
{
    [JsonPropertyName("user")] public UserDto User { get; set; } = new();
    [JsonPropertyName("claimed_items")] public List<ClaimedDropItemDto> ClaimedItems { get; set; } = [];
    [JsonPropertyName("drops")] public DropStatusDto Drops { get; set; } = new();
}

public static class Session
{
    public static UserDto? CurrentUser { get; set; }
    public static long CurrentUserId => CurrentUser?.Id ?? -1;
}
