using System.Collections.ObjectModel;
using Avalonia.Media;
using Avalonia.Threading;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using MarketClient.Models;
using MarketClient.Services;

namespace MarketClient.ViewModels;

/// <summary>
/// Central MVVM ViewModel for the Tarkov Flea Market terminal.
/// Node/React analogy: think of this like a Zustand/Redux store combined with
/// async thunks — [ObservableProperty] auto-notifies Avalonia XAML bindings on change.
/// </summary>
public partial class MainWindowViewModel : ObservableObject, IDisposable
{
    private readonly MarketApiClient _api;
    private readonly MarketWebSocketClient _ws;
    private CancellationTokenSource? _searchDebounceCts;
    private CancellationTokenSource? _feeDebounceCts;
    private int _refreshScheduled;
    private bool _disposed;

    // --- Login State ---
    [ObservableProperty] private bool _isLoggedIn;
    [ObservableProperty] private bool _isLoggingIn;
    [ObservableProperty] private string _loginUsernameInput = "";
    [ObservableProperty] private string _loginErrorText = "";

    public bool CanLogin => !IsLoggingIn;
    partial void OnIsLoggingInChanged(bool value) => OnPropertyChanged(nameof(CanLogin));

    // --- Header / Player State ---
    [ObservableProperty] private string _username = "";
    [ObservableProperty] private long _roubles;
    [ObservableProperty] private long _dollars;
    [ObservableProperty] private long _euros;
    [ObservableProperty] private double _traderReputation;

    [ObservableProperty] private bool _wsConnected;
    [ObservableProperty] private string _wsStatusText = "CONNECTING...";
    [ObservableProperty] private IBrush _wsStatusBrush = UiBrushes.Amber;
    [ObservableProperty] private int _liveEventsCount;

    [ObservableProperty] private string _statusMessage = "Connecting to market_core (:3000) & go-market-engine (:8080)...";
    [ObservableProperty] private IBrush _statusBrush = UiBrushes.Muted;
    [ObservableProperty] private string _latestTickerText = "Waiting for live market stream...";
    [ObservableProperty] private IBrush _latestTickerBrush = UiBrushes.Muted;

    // --- Browse Market State ---
    [ObservableProperty] private string _selectedCategory = "All";
    [ObservableProperty] private string _searchText = "";
    [ObservableProperty] private string _selectedSort = "price_asc";
    [ObservableProperty] private bool _autoRefreshEnabled = true;
    [ObservableProperty] private bool _isLoading;

    // --- List on Market Modal State ---
    [ObservableProperty] private bool _isListModalOpen;
    [ObservableProperty] private StashItemDto? _selectedStashItem;
    [ObservableProperty] private string _listPriceText = "";
    [ObservableProperty] private string _listQuantityText = "1";
    [ObservableProperty] private long _previewFee;
    [ObservableProperty] private string _feePreviewText = "—";
    [ObservableProperty] private string _netProceedsText = "—";
    [ObservableProperty] private IBrush _feePreviewBrush = UiBrushes.Gold;
    [ObservableProperty] private bool _canConfirmListing;
    [ObservableProperty] private string _modalErrorText = "";

    [ObservableProperty] private bool isTickerVisible = true;

    public ObservableCollection<string> Categories { get; } = ["All"];
    public ObservableCollection<string> SortOptions { get; } = ["price_asc", "price_desc", "newest"];
    public ObservableCollection<ListingDto> Listings { get; } = [];
    public ObservableCollection<StashItemDto> StashItems { get; } = [];
    public ObservableCollection<ListingDto> MyActiveListings { get; } = [];
    public ObservableCollection<ActivityLogEntry> ActivityLogs { get; } = [];

    public string FormattedRoubles => $"{Roubles:N0} ₽";
    public string FormattedDollars => $"${Dollars:N0}";
    public string FormattedEuros => $"€{Euros:N0}";
    public string FormattedRep => $"REP {TraderReputation:F2}";
    public string ActiveListingsHeader => $"MY ACTIVE OFFERS ({MyActiveListings.Count})";

    partial void OnRoublesChanged(long value) => OnPropertyChanged(nameof(FormattedRoubles));
    partial void OnDollarsChanged(long value) => OnPropertyChanged(nameof(FormattedDollars));
    partial void OnEurosChanged(long value) => OnPropertyChanged(nameof(FormattedEuros));
    partial void OnTraderReputationChanged(double value) => OnPropertyChanged(nameof(FormattedRep));

    partial void OnSelectedCategoryChanged(string value) => _ = RefreshListingsAsync();
    partial void OnSelectedSortChanged(string value) => _ = RefreshListingsAsync();

    partial void OnSearchTextChanged(string value)
    {
        _searchDebounceCts?.Cancel();
        _searchDebounceCts = new CancellationTokenSource();
        var token = _searchDebounceCts.Token;

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(200, token);
                await Dispatcher.UIThread.InvokeAsync(() => RefreshListingsAsync());
            }
            catch (OperationCanceledException) { }
        }, token);
    }

    partial void OnListPriceTextChanged(string value) => ScheduleFeePreview();
    partial void OnListQuantityTextChanged(string value) => ScheduleFeePreview();

    public MainWindowViewModel()
    {
        _api = new MarketApiClient();
        _ws = new MarketWebSocketClient();
        LoginUsernameInput = _api.Username;

        _ws.ConnectionStateChanged += HandleWsStateChanged;
        _ws.EventReceived += HandleWsEvent;
    }

    public async Task InitializeAsync()
    {
        _ws.Start();
        await LoadCatalogAsync();
        await Task.WhenAll(RefreshListingsAsync(), LoadRecentTradesAsync());
    }

    [RelayCommand]
    public async Task LoginAsync()
    {
        var desired = LoginUsernameInput.Trim();
        if (string.IsNullOrWhiteSpace(desired))
        {
            LoginErrorText = "Please enter a username.";
            return;
        }

        try
        {
            IsLoggingIn = true;
            LoginErrorText = "";

            var resp = await _api.LoginAsync(desired);
            Session.CurrentUser = resp.User;
            Username = resp.User.Username;
            Roubles = resp.User.Roubles;
            Dollars = resp.User.Dollars;
            Euros = resp.User.Euros;
            TraderReputation = resp.User.TraderReputation;
            IsLoggedIn = true;

            SetStatus(
                resp.Created
                    ? $"Created new trader account '{Username}' ({Roubles:N0} ₽)."
                    : $"Logged in as '{Username}'.",
                UiBrushes.Green);

            await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync(), LoadRecentTradesAsync());
        }
        catch (MarketApiException ex)
        {
            LoginErrorText = ex.Message;
        }
        catch (Exception ex)
        {
            LoginErrorText = $"Connection error: {ex.Message}";
        }
        finally
        {
            IsLoggingIn = false;
        }
    }

    [RelayCommand]
    public void SwitchUser()
    {
        _api.ClearUsername();
        Session.CurrentUser = null;
        IsLoggedIn = false;
        IsListModalOpen = false;
        Username = "";
        Roubles = 0;
        Dollars = 0;
        Euros = 0;
        TraderReputation = 0;
        StashItems.Clear();
        MyActiveListings.Clear();
        OnPropertyChanged(nameof(ActiveListingsHeader));
        LoginErrorText = "";
    }

    private async Task LoadCatalogAsync()
    {
        try
        {
            var resp = await _api.GetItemsAsync();
            Categories.Clear();
            Categories.Add("All");
            foreach (var cat in resp.Categories)
                Categories.Add(cat);
        }
        catch (Exception ex)
        {
            SetStatus($"Could not load catalog from {_api.BaseUrl}: {ex.Message}", UiBrushes.Red);
        }
    }

    [RelayCommand]
    public async Task RefreshAllAsync()
    {
        await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync());
        SetStatus("Market and stash synced.", UiBrushes.Gold);
    }

    [RelayCommand]
    public async Task RefreshListingsAsync()
    {
        try
        {
            IsLoading = true;
            var resp = await _api.GetListingsAsync(SelectedCategory, SearchText, SelectedSort, 150);

            // DISABLED: Break
            // Listings.Clear();
            // foreach (var listing in resp.Listings)
            //     Listings.Add(listing);

            foreach (var listing in resp.Listings)
            {
                listing.CurrentUserId = Session.CurrentUserId;
            }

            //TEMPORARILY DISABLED: To test out updated methods
            // await Dispatcher.UIThread.InvokeAsync(() =>
            // {
            //     var incoming = resp.Listings.ToDictionary(x => x.Id);

            //     // Hapus listing yang sudah tidak tersedia.
            //     for (int i = Listings.Count - 1; i >= 0; i--)
            //     {
            //         if (!incoming.ContainsKey(Listings[i].Id))
            //             Listings.RemoveAt(i);
            //     }

            //     // Tambahkan listing baru.
            //     foreach (var listing in resp.Listings)
            //     {
            //         listing.CurrentUserId = Session.CurrentUserId;

            //         if (!Listings.Any(x => x.Id == listing.Id))
            //             Listings.Add(listing);
            //     }
            // });

            await Dispatcher.UIThread.InvokeAsync(() =>
            {
                var incoming = resp.Listings.ToDictionary(x => x.Id);

                for (int i = Listings.Count - 1; i >= 0; i--)
                {
                    if (!incoming.ContainsKey(Listings[i].Id))
                        Listings.RemoveAt(i);
                }

                foreach (var listing in resp.Listings)
                {
                    listing.CurrentUserId = Session.CurrentUserId;

                    var existing = Listings.FirstOrDefault(x => x.Id == listing.Id);

                    if (existing == null)
                    {
                        Listings.Add(listing);
                    }
                    else
                    {
                        var index = Listings.IndexOf(existing);
                        Listings[index] = listing;
                    }
                }
            });

            if (StatusMessage.StartsWith("Connecting"))
                SetStatus($"Connected to {_api.BaseUrl} — {resp.Count} active offers.", UiBrushes.Green);
        }
        catch (Exception ex)
        {
            SetStatus($"Rails API unreachable ({_api.BaseUrl}): {ex.Message}", UiBrushes.Red);
        }
        finally
        {
            IsLoading = false;
        }
    }

    [RelayCommand]
    public async Task RefreshStashAsync()
    {
        if (!IsLoggedIn) return;

        try
        {
            var resp = await _api.GetStashAsync();
            Session.CurrentUser = resp.User;
            Username = resp.User.Username;
            Roubles = resp.User.Roubles;
            Dollars = resp.User.Dollars;
            Euros = resp.User.Euros;
            TraderReputation = resp.User.TraderReputation;

            StashItems.Clear();
            foreach (var item in resp.StashItems)
                StashItems.Add(item);

            MyActiveListings.Clear();
            foreach (var offer in resp.ActiveListings)
                MyActiveListings.Add(offer);

            OnPropertyChanged(nameof(ActiveListingsHeader));
        }
        catch (Exception ex)
        {
            SetStatus($"Failed loading stash: {ex.Message}", UiBrushes.Red);
        }
    }

    private async Task LoadRecentTradesAsync()
    {
        try
        {
            var resp = await _api.GetRecentTransactionsAsync(25);
            foreach (var tx in resp.Transactions.AsEnumerable().Reverse())
            {
                AddLogEntry(new ActivityLogEntry
                {
                    Time = FormatIsoTime(tx.Timestamp),
                    Tag = "HIST",
                    TagBrush = UiBrushes.Muted,
                    Message = $"{tx.BuyerUsername} bought {tx.Quantity}x {tx.ItemName} from {tx.SellerUsername} for {tx.TotalPrice:N0} ₽",
                    MessageBrush = UiBrushes.Muted
                });
            }
        }
        catch
        {
            // Non-fatal on boot
        }
    }

    [RelayCommand]
    public async Task BuyListingAsync(ListingDto? listing)
    {
        if (listing is null) return;

        try
        {
            // Buy 1 unit per click for fast Tarkov sniping
            var resp = await _api.BuyListingAsync(listing.Id, quantity: 1);
            Roubles = resp.BuyerRoubles;
            SetStatus(
                $"PURCHASED 1x {listing.ItemName} from {listing.SellerUsername} for {resp.Transaction.TotalPrice:N0} ₽",
                UiBrushes.Green);

            await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync());
        }
        catch (MarketApiException ex) when (ex.StatusCode == 409)
        {
            SetStatus($"OUT OF STOCK! {listing.ItemName} was already sniped by another trader.", UiBrushes.Amber);
            await RefreshListingsAsync();
        }
        catch (MarketApiException ex)
        {
            SetStatus($"Purchase rejected: {ex.Message}", UiBrushes.Red);
        }
        catch (Exception ex)
        {
            SetStatus($"Network error buying item: {ex.Message}", UiBrushes.Red);
        }
    }

    // --- List on Market Modal Commands ---

    [RelayCommand]
    public void OpenListModal(StashItemDto? item)
    {
        if (item is null) return;

        SelectedStashItem = item;
        ListPriceText = item.BasePrice.ToString();
        ListQuantityText = "1";
        ModalErrorText = "";
        FeePreviewText = "Calculating...";
        NetProceedsText = "—";
        CanConfirmListing = false;
        IsListModalOpen = true;

        ScheduleFeePreview();
    }

    [RelayCommand]
    public void CloseListModal()
    {
        IsListModalOpen = false;
        SelectedStashItem = null;
        ModalErrorText = "";
    }

    [RelayCommand]
    public void ApplyPricePreset(string? preset)
    {
        if (SelectedStashItem is null) return;
        var basePrice = SelectedStashItem.BasePrice;

        var multiplier = preset switch
        {
            "dump" => 0.75,     // Below 80% -> test triggering Go Snipers!
            "undercut" => 0.95,
            "plus5" => 1.05,
            _ => 1.00
        };

        var target = Math.Max(1L, (long)Math.Round(basePrice * multiplier));
        ListPriceText = target.ToString();
    }

    private void ScheduleFeePreview()
    {
        if (!IsListModalOpen || SelectedStashItem is null) return;

        _feeDebounceCts?.Cancel();
        _feeDebounceCts = new CancellationTokenSource();
        var token = _feeDebounceCts.Token;

        if (!long.TryParse(ListPriceText.Replace(",", "").Trim(), out var price) || price <= 0)
        {
            FeePreviewText = "Enter valid price > 0";
            FeePreviewBrush = UiBrushes.Red;
            NetProceedsText = "—";
            CanConfirmListing = false;
            return;
        }

        if (!int.TryParse(ListQuantityText.Trim(), out var qty) || qty <= 0 || qty > SelectedStashItem.Quantity)
        {
            FeePreviewText = $"Quantity must be 1..{SelectedStashItem.Quantity}";
            FeePreviewBrush = UiBrushes.Red;
            NetProceedsText = "—";
            CanConfirmListing = false;
            return;
        }

        var itemId = SelectedStashItem.ItemId;
        ModalErrorText = "";

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(150, token);
                var preview = await _api.GetFeePreviewAsync(itemId, price, qty, token);
                await Dispatcher.UIThread.InvokeAsync(() =>
                {
                    if (!IsListModalOpen || SelectedStashItem?.ItemId != itemId) return;

                    PreviewFee = preview.Fee;
                    var gross = price * qty;
                    var net = gross - preview.Fee;

                    FeePreviewText = preview.CanAfford
                        ? $"{preview.Fee:N0} ₽"
                        : $"{preview.Fee:N0} ₽ (INSUFFICIENT ROUBLES)";
                    FeePreviewBrush = preview.CanAfford ? UiBrushes.Amber : UiBrushes.Red;
                    NetProceedsText = $"{net:N0} ₽ (gross {gross:N0} ₽)";
                    CanConfirmListing = preview.CanAfford;
                });
            }
            catch (OperationCanceledException) { }
            catch (Exception ex)
            {
                await Dispatcher.UIThread.InvokeAsync(() =>
                {
                    FeePreviewText = $"Fee check failed: {ex.Message}";
                    FeePreviewBrush = UiBrushes.Red;
                    CanConfirmListing = false;
                });
            }
        }, token);
    }

    [RelayCommand]
    public async Task ConfirmCreateListingAsync()
    {
        if (SelectedStashItem is null) return;

        if (!long.TryParse(ListPriceText.Replace(",", "").Trim(), out var price) || price <= 0 ||
            !int.TryParse(ListQuantityText.Trim(), out var qty) || qty <= 0)
        {
            ModalErrorText = "Please enter a valid price and quantity.";
            return;
        }

        try
        {
            CanConfirmListing = false;
            var item = SelectedStashItem;
            var resp = await _api.CreateListingAsync(item.ItemId, price, qty, item.FoundInRaid);
            Roubles = resp.SellerRoubles;
            CloseListModal();

            SetStatus(
                $"LISTED {qty}x {item.ItemName} @ {price:N0} ₽ (fee paid: {resp.Listing.FeePaid:N0} ₽)",
                UiBrushes.Gold);

            await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync());
        }
        catch (MarketApiException ex)
        {
            ModalErrorText = ex.Message;
            CanConfirmListing = true;
        }
        catch (Exception ex)
        {
            ModalErrorText = $"Error creating listing: {ex.Message}";
            CanConfirmListing = true;
        }
    }

    [RelayCommand]
    public void ClearActivityLog()
    {
        ActivityLogs.Clear();
    }

    // --- Real-Time WebSocket Event Handling ---

    private void HandleWsStateChanged(bool connected, string statusText)
    {
        Dispatcher.UIThread.Post(() =>
        {
            WsConnected = connected;
            WsStatusText = statusText;
            WsStatusBrush = connected ? UiBrushes.Green : UiBrushes.Amber;
        });
    }

    [RelayCommand]
    private void ToggleTicker()
    {
        IsTickerVisible = !IsTickerVisible;
    }

    private void HandleWsEvent(MarketEventDto ev)
    {
        Dispatcher.UIThread.Post(() =>
        {
            LiveEventsCount++;
            var entry = BuildLogEntry(ev);
            AddLogEntry(entry);

            LatestTickerText = $"[{entry.Tag}] {entry.Message}";
            LatestTickerBrush = entry.TagBrush;

            // If a bot just bought one of OUR listings, refresh stash immediately so Roubles tick up!
            if (ev.Event == "ITEM_SOLD" &&
                string.Equals(ev.SellerUsername, Username, StringComparison.OrdinalIgnoreCase))
            {
                SetStatus(
                    $"SOLD! {ev.BuyerUsername} bought {ev.QuantitySold}x {ev.ItemName} for +{ev.TotalPrice:N0} ₽!",
                    UiBrushes.Green);
                _ = RefreshStashAsync();
            }

            // Throttled live refresh of the active listings grid
            if (AutoRefreshEnabled && (ev.Event is "NEW_LISTING" or "ITEM_SOLD"))
            {
                ScheduleThrottledMarketRefresh();
            }
        });
    }

    private void ScheduleThrottledMarketRefresh()
    {
        if (Interlocked.CompareExchange(ref _refreshScheduled, 1, 0) != 0)
            return;

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(2000); //previously 500
                if (!_disposed)
                    await Dispatcher.UIThread.InvokeAsync(() => RefreshListingsAsync());
            }
            finally
            {
                Interlocked.Exchange(ref _refreshScheduled, 0);
            }
        });
    }

    private static ActivityLogEntry BuildLogEntry(MarketEventDto ev)
    {
        var time = FormatIsoTime(ev.Timestamp);
        return ev.Event switch
        {
            "NEW_LISTING" when ev.BasePrice > 0 && ev.PricePerUnit < ev.BasePrice * 0.80 => new ActivityLogEntry
            {
                Time = time,
                Tag = "DEAL!",
                TagBrush = UiBrushes.Amber,
                Message = $"{ev.SellerUsername} dumped {ev.Quantity}x {ev.ItemName} @ {ev.PricePerUnit:N0} ₽ (base {ev.BasePrice:N0} ₽)",
                MessageBrush = UiBrushes.Amber
            },
            "NEW_LISTING" => new ActivityLogEntry
            {
                Time = time,
                Tag = "LIST",
                TagBrush = UiBrushes.Blue,
                Message = $"{ev.SellerUsername} listed {ev.Quantity}x {ev.ItemName} @ {ev.PricePerUnit:N0} ₽",
                MessageBrush = UiBrushes.Bone
            },
            "ITEM_SOLD" => new ActivityLogEntry
            {
                Time = time,
                Tag = "SOLD",
                TagBrush = UiBrushes.Green,
                Message = $"{ev.BuyerUsername} bought {ev.QuantitySold}x {ev.ItemName} from {ev.SellerUsername} for {ev.TotalPrice:N0} ₽",
                MessageBrush = UiBrushes.Bone
            },
            "PRICE_UPDATE" => new ActivityLogEntry
            {
                Time = time,
                Tag = "PRICE",
                TagBrush = ev.DeltaPercent < 0 ? UiBrushes.Teal : UiBrushes.Red,
                Message = $"{ev.ItemName} floor: {ev.PreviousPrice:N0} ₽ → {ev.NewPrice:N0} ₽ ({(ev.DeltaPercent >= 0 ? "+" : "")}{ev.DeltaPercent:F1}%)",
                MessageBrush = ev.DeltaPercent < 0 ? UiBrushes.Teal : UiBrushes.Red
            },
            _ => new ActivityLogEntry
            {
                Time = time,
                Tag = ev.Event,
                TagBrush = UiBrushes.Muted,
                Message = $"{ev.ItemName}",
                MessageBrush = UiBrushes.Muted
            }
        };
    }

    
    private void AddLogEntry(ActivityLogEntry entry)
    {
        ActivityLogs.Insert(0, entry);
        while (ActivityLogs.Count > 250)
            ActivityLogs.RemoveAt(ActivityLogs.Count - 1);
    }

    // DISABLED: Testing is postponed
    // private void AddLogEntry(ActivityLogEntry entry)
    // {
    //     ActivityLogs.Add(entry);

    //     while (ActivityLogs.Count > 250)
    //         ActivityLogs.RemoveAt(0);
    // }

    private void SetStatus(string message, IBrush brush)
    {
        StatusMessage = message;
        StatusBrush = brush;
    }

    private static string FormatIsoTime(string iso)
    {
        return DateTimeOffset.TryParse(iso, out var dto)
            ? dto.ToLocalTime().ToString("HH:mm:ss")
            : DateTime.Now.ToString("HH:mm:ss");
    }

    public void Dispose()
    {
        _disposed = true;
        _searchDebounceCts?.Cancel();
        _feeDebounceCts?.Cancel();
        _ws.Dispose();
        _api.Dispose();
    }
}
