using System.Collections.ObjectModel;
using Avalonia.Media;
using Avalonia.Media.Imaging;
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
    private readonly DispatcherTimer _dropsTimer;
    private DateTime _lastTickUtc = DateTime.UtcNow;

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
    [ObservableProperty] private ListingDto? _editingListing;
    [ObservableProperty] private string _listPriceText = "";
    [ObservableProperty] private string _listQuantityText = "1";
    [ObservableProperty] private long _previewFee;
    [ObservableProperty] private string _feePreviewText = "—";
    [ObservableProperty] private string _netProceedsText = "—";
    [ObservableProperty] private IBrush _feePreviewBrush = UiBrushes.Gold;
    [ObservableProperty] private bool _canConfirmListing;
    [ObservableProperty] private string _modalErrorText = "";

    public bool IsEditingListing => EditingListing is not null;
    public string ModalTitle => IsEditingListing ? "EDIT OFFER — FLEA MARKET" : "ADD OFFER — FLEA MARKET";
    public string ModalConfirmText => IsEditingListing ? "SAVE CHANGES" : "PLACE OFFER";
    public string ModalItemName => EditingListing?.ItemName ?? SelectedStashItem?.ItemName ?? "";
    public string ModalItemCategory => EditingListing?.Category ?? SelectedStashItem?.Category ?? "";
    public string ModalItemBasePrice => EditingListing?.FormattedBasePrice ?? SelectedStashItem?.FormattedBasePrice ?? "";
    public string ModalMaxQtyText => IsEditingListing ? $"Listed: {EditingListing!.Quantity} (+{GetStashQuantity(EditingListing.ItemId)} in stash)" : $"Owned: {SelectedStashItem?.Quantity ?? 0}";
    public string FeeLabelText => IsEditingListing ? "Adjusted Market Fee:" : "Tarkov Listing Fee (Rails):";

    partial void OnEditingListingChanged(ListingDto? value) => NotifyModalMetadataChanged();
    partial void OnSelectedStashItemChanged(StashItemDto? value) => NotifyModalMetadataChanged();

    private void NotifyModalMetadataChanged()
    {
        OnPropertyChanged(nameof(IsEditingListing));
        OnPropertyChanged(nameof(ModalTitle));
        OnPropertyChanged(nameof(ModalConfirmText));
        OnPropertyChanged(nameof(ModalItemName));
        OnPropertyChanged(nameof(ModalItemCategory));
        OnPropertyChanged(nameof(ModalItemBasePrice));
        OnPropertyChanged(nameof(ModalMaxQtyText));
        OnPropertyChanged(nameof(FeeLabelText));
    }

    private int GetStashQuantity(long itemId) => StashItems.Where(s => s.ItemId == itemId).Sum(s => s.Quantity);

    [ObservableProperty] private bool isTickerVisible = true;

    public ObservableCollection<string> Categories { get; } = ["All"];
    public ObservableCollection<string> SortOptions { get; } = ["price_asc", "price_desc", "newest"];
    public ObservableCollection<ListingDto> Listings { get; } = [];
    public ObservableCollection<StashItemDto> StashItems { get; } = [];
    public ObservableCollection<ListingDto> MyActiveListings { get; } = [];
    public ObservableCollection<ActivityLogEntry> ActivityLogs { get; } = [];
    public ObservableCollection<ClaimedDropItemDto> RecentClaimedDrops { get; } = [];

    // --- Free Drops State ---
    [ObservableProperty] private int _dropsAvailable;
    [ObservableProperty] private int _maxDrops = 14;
    [ObservableProperty] private int _dropsPerDay = 2;
    [ObservableProperty] private int _maxStackDays = 7;
    [ObservableProperty] private int _secondsUntilNextDrop;
    [ObservableProperty] private bool _isClaimingDrops;
    [ObservableProperty] private string _dropsStatusText = "Log in to view and claim free item drops.";
    [ObservableProperty] private IBrush _dropsStatusBrush = UiBrushes.Muted;

    public bool CanClaimDrop => IsLoggedIn && DropsAvailable > 0 && !IsClaimingDrops;
    public string DropsTabHeader => DropsAvailable > 0 ? $"DROPS ({DropsAvailable})" : "DROPS";
    public string DropsCountDisplay => $"{DropsAvailable} / {MaxDrops}";
    public string DropsScheduleDisplay => $"{DropsPerDay} FREE DROPS / DAY  •  STACKS UP TO {MaxStackDays} DAYS ({MaxDrops} MAX)";
    public string NextDropCountdownText => DropsAvailable >= MaxDrops
        ? "STACK FULL (MAX 7 DAYS)"
        : FormatCountdown(SecondsUntilNextDrop);

    partial void OnDropsAvailableChanged(int value)
    {
        OnPropertyChanged(nameof(CanClaimDrop));
        OnPropertyChanged(nameof(DropsTabHeader));
        OnPropertyChanged(nameof(DropsCountDisplay));
        OnPropertyChanged(nameof(NextDropCountdownText));
    }

    partial void OnMaxDropsChanged(int value)
    {
        OnPropertyChanged(nameof(DropsCountDisplay));
        OnPropertyChanged(nameof(DropsScheduleDisplay));
        OnPropertyChanged(nameof(NextDropCountdownText));
    }

    partial void OnDropsPerDayChanged(int value) => OnPropertyChanged(nameof(DropsScheduleDisplay));
    partial void OnMaxStackDaysChanged(int value) => OnPropertyChanged(nameof(DropsScheduleDisplay));
    partial void OnSecondsUntilNextDropChanged(int value) => OnPropertyChanged(nameof(NextDropCountdownText));
    partial void OnIsClaimingDropsChanged(bool value) => OnPropertyChanged(nameof(CanClaimDrop));
    partial void OnIsLoggedInChanged(bool value)
    {
        OnPropertyChanged(nameof(CanClaimDrop));
        OnPropertyChanged(nameof(CanUpdateUsername));
        OnPropertyChanged(nameof(CanDeleteAccount));
        OnPropertyChanged(nameof(CanEditAvatar));
        OnPropertyChanged(nameof(CanDeleteAvatar));
    }

    // --- Settings State ---
    [ObservableProperty] private string _settingsNewUsername = "";
    [ObservableProperty] private string _settingsUsernameFeedback = "";
    [ObservableProperty] private IBrush _settingsUsernameFeedbackBrush = UiBrushes.Muted;
    [ObservableProperty] private bool _isUpdatingUsername;

    [ObservableProperty] private string _deleteConfirmUsernameInput = "";
    [ObservableProperty] private string _settingsDeleteFeedback = "";
    [ObservableProperty] private IBrush _settingsDeleteFeedbackBrush = UiBrushes.Muted;
    [ObservableProperty] private bool _isDeletingAccount;

    [ObservableProperty] private Bitmap? _profilePictureBitmap;
    [ObservableProperty] private string _profilePictureStorageBadge = "NONE";
    [ObservableProperty] private string _settingsAvatarFeedback = "";
    [ObservableProperty] private IBrush _settingsAvatarFeedbackBrush = UiBrushes.Muted;
    [ObservableProperty] private bool _isUpdatingAvatar;

    public bool HasProfilePicture => ProfilePictureBitmap is not null;
    public string ProfilePictureInitial => string.IsNullOrWhiteSpace(Username) ? "?" : Username.Trim()[0].ToString().ToUpperInvariant();
    public string AvatarActionButtonText => HasProfilePicture ? "CHANGE PICTURE" : "ADD PICTURE";
    public bool CanEditAvatar => IsLoggedIn && !IsUpdatingAvatar && !IsDeletingAccount;
    public bool CanDeleteAvatar => IsLoggedIn && HasProfilePicture && !IsUpdatingAvatar && !IsDeletingAccount;

    public bool CanUpdateUsername => IsLoggedIn && !IsUpdatingUsername && !IsDeletingAccount;
    public bool CanDeleteAccount => IsLoggedIn && !IsDeletingAccount && !IsUpdatingUsername
        && !string.IsNullOrWhiteSpace(Username)
        && string.Equals(DeleteConfirmUsernameInput.Trim(), Username, StringComparison.Ordinal);

    partial void OnProfilePictureBitmapChanged(Bitmap? oldValue, Bitmap? newValue)
    {
        oldValue?.Dispose();
        OnPropertyChanged(nameof(HasProfilePicture));
        OnPropertyChanged(nameof(AvatarActionButtonText));
        OnPropertyChanged(nameof(CanDeleteAvatar));
    }

    partial void OnIsUpdatingAvatarChanged(bool value)
    {
        OnPropertyChanged(nameof(CanEditAvatar));
        OnPropertyChanged(nameof(CanDeleteAvatar));
    }

    partial void OnIsUpdatingUsernameChanged(bool value)
    {
        OnPropertyChanged(nameof(CanUpdateUsername));
        OnPropertyChanged(nameof(CanDeleteAccount));
    }

    partial void OnIsDeletingAccountChanged(bool value)
    {
        OnPropertyChanged(nameof(CanUpdateUsername));
        OnPropertyChanged(nameof(CanDeleteAccount));
        OnPropertyChanged(nameof(CanEditAvatar));
        OnPropertyChanged(nameof(CanDeleteAvatar));
    }

    partial void OnDeleteConfirmUsernameInputChanged(string value) => OnPropertyChanged(nameof(CanDeleteAccount));
    partial void OnUsernameChanged(string value)
    {
        OnPropertyChanged(nameof(CanDeleteAccount));
        OnPropertyChanged(nameof(ProfilePictureInitial));
    }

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

        _dropsTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _dropsTimer.Tick += OnDropsTimerTick;
        _dropsTimer.Start();
    }

    private void OnDropsTimerTick(object? sender, EventArgs e)
    {
        var nowUtc = DateTime.UtcNow;
        var delta = Math.Abs((nowUtc - _lastTickUtc).TotalSeconds);
        _lastTickUtc = nowUtc;

        if (!IsLoggedIn)
            return;

        // If the system clock jumped by more than 10 seconds, re-sync with backend immediately.
        if (delta > 10)
        {
            _ = RefreshDropsAsync();
            return;
        }

        if (DropsAvailable >= MaxDrops)
            return;

        if (SecondsUntilNextDrop > 0)
        {
            SecondsUntilNextDrop--;
            if (SecondsUntilNextDrop == 0)
            {
                _ = RefreshDropsAsync();
            }
        }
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
            SettingsNewUsername = resp.User.Username;
            SettingsUsernameFeedback = "";
            DeleteConfirmUsernameInput = "";
            SettingsDeleteFeedback = "";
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

            await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync(), LoadRecentTradesAsync(), RefreshDropsAsync(), LoadProfilePictureAsync(resp.User));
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
        RecentClaimedDrops.Clear();
        DropsAvailable = 0;
        SecondsUntilNextDrop = 0;
        DropsStatusText = "Log in to view and claim free item drops.";
        DropsStatusBrush = UiBrushes.Muted;
        OnPropertyChanged(nameof(ActiveListingsHeader));
        LoginErrorText = "";
        SettingsNewUsername = "";
        SettingsUsernameFeedback = "";
        DeleteConfirmUsernameInput = "";
        SettingsDeleteFeedback = "";
        ProfilePictureBitmap = null;
        ProfilePictureStorageBadge = "NONE";
        SettingsAvatarFeedback = "";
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
        await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync(), RefreshDropsAsync());
        SetStatus("Market, stash, and drops synced.", UiBrushes.Gold);
    }

    [RelayCommand]
    public async Task RefreshDropsAsync()
    {
        if (!IsLoggedIn)
            return;

        try
        {
            var resp = await _api.GetDropsAsync();
            ApplyDropStatus(resp.Drops);
            DropsStatusText = DropsAvailable > 0
                ? $"{DropsAvailable} free item drop(s) ready to claim."
                : "No drops available right now. Check back when the timer completes.";
            DropsStatusBrush = DropsAvailable > 0 ? UiBrushes.Green : UiBrushes.Muted;
        }
        catch (Exception ex)
        {
            DropsStatusText = $"Failed to sync drops: {ex.Message}";
            DropsStatusBrush = UiBrushes.Red;
        }
    }

    [RelayCommand]
    public Task ClaimOneDropAsync() => ClaimDropsInternalAsync(count: 1, claimAll: false);

    [RelayCommand]
    public Task ClaimAllDropsAsync() => ClaimDropsInternalAsync(count: null, claimAll: true);

    private async Task ClaimDropsInternalAsync(int? count, bool claimAll)
    {
        if (!IsLoggedIn || IsClaimingDrops || DropsAvailable <= 0)
            return;

        try
        {
            IsClaimingDrops = true;
            var resp = await _api.ClaimDropsAsync(count, claimAll);
            ApplyDropStatus(resp.Drops);

            var totalClaimed = resp.ClaimedItems.Sum(i => i.Quantity);
            foreach (var item in resp.ClaimedItems)
            {
                RecentClaimedDrops.Insert(0, item);
            }
            while (RecentClaimedDrops.Count > 50)
                RecentClaimedDrops.RemoveAt(RecentClaimedDrops.Count - 1);

            var summary = string.Join(", ", resp.ClaimedItems.Select(i => $"{i.Quantity}x {i.ItemName}"));
            DropsStatusText = $"Claimed {totalClaimed} drop(s): {summary} (added to Stash as FIR).";
            DropsStatusBrush = UiBrushes.Green;
            SetStatus($"Claimed {totalClaimed} free drop(s) -> added to Stash!", UiBrushes.Green);

            await RefreshStashAsync();
        }
        catch (MarketApiException ex)
        {
            DropsStatusText = ex.Message;
            DropsStatusBrush = UiBrushes.Red;
        }
        catch (Exception ex)
        {
            DropsStatusText = $"Drop claim error: {ex.Message}";
            DropsStatusBrush = UiBrushes.Red;
        }
        finally
        {
            IsClaimingDrops = false;
        }
    }

    private void ApplyDropStatus(DropStatusDto status)
    {
        MaxDrops = status.MaxDrops > 0 ? status.MaxDrops : 14;
        DropsPerDay = status.DropsPerDay > 0 ? status.DropsPerDay : 2;
        MaxStackDays = status.MaxStackDays > 0 ? status.MaxStackDays : 7;
        DropsAvailable = status.DropsAvailable;
        SecondsUntilNextDrop = status.SecondsUntilNextDrop;
    }

    private static string FormatCountdown(int totalSeconds)
    {
        if (totalSeconds <= 0)
            return "00:00:00";

        var ts = TimeSpan.FromSeconds(totalSeconds);
        return $"{(int)ts.TotalHours:D2}:{ts.Minutes:D2}:{ts.Seconds:D2}";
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

        EditingListing = null;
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
    public void OpenEditModal(ListingDto? listing)
    {
        if (listing is null) return;

        SelectedStashItem = null;
        EditingListing = listing;
        ListPriceText = listing.PricePerUnit.ToString();
        ListQuantityText = listing.Quantity.ToString();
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
        EditingListing = null;
        ModalErrorText = "";
    }

    [RelayCommand]
    public void ApplyPricePreset(string? preset)
    {
        var basePrice = EditingListing?.BasePrice ?? SelectedStashItem?.BasePrice ?? 0;
        if (basePrice <= 0) return;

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
        if (!IsListModalOpen || (SelectedStashItem is null && EditingListing is null)) return;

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

        var maxQty = EditingListing is not null
            ? EditingListing.Quantity + GetStashQuantity(EditingListing.ItemId)
            : SelectedStashItem!.Quantity;

        if (!int.TryParse(ListQuantityText.Trim(), out var qty) || qty <= 0 || qty > maxQty)
        {
            FeePreviewText = $"Quantity must be 1..{maxQty}";
            FeePreviewBrush = UiBrushes.Red;
            NetProceedsText = "—";
            CanConfirmListing = false;
            return;
        }

        var itemId = EditingListing?.ItemId ?? SelectedStashItem!.ItemId;
        var editingId = EditingListing?.Id;
        var previousFee = EditingListing?.FeePaid ?? 0;
        ModalErrorText = "";

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(150, token);
                var preview = await _api.GetFeePreviewAsync(itemId, price, qty, token);
                await Dispatcher.UIThread.InvokeAsync(() =>
                {
                    if (!IsListModalOpen) return;
                    if (editingId.HasValue && EditingListing?.Id != editingId) return;
                    if (!editingId.HasValue && SelectedStashItem?.ItemId != itemId) return;

                    PreviewFee = preview.Fee;
                    var gross = price * qty;
                    var net = gross - preview.Fee;

                    if (editingId.HasValue)
                    {
                        var delta = preview.Fee - previousFee;
                        var canAffordDelta = delta <= 0 || Roubles >= delta;
                        var deltaStr = delta > 0 ? $"+{delta:N0} ₽ extra" : delta < 0 ? $"{-delta:N0} ₽ refund" : "no change";
                        FeePreviewText = canAffordDelta
                            ? $"{preview.Fee:N0} ₽ ({deltaStr})"
                            : $"{preview.Fee:N0} ₽ ({deltaStr} - INSUFFICIENT ROUBLES)";
                        FeePreviewBrush = canAffordDelta ? (delta < 0 ? UiBrushes.Green : UiBrushes.Amber) : UiBrushes.Red;
                        NetProceedsText = $"{net:N0} ₽ (gross {gross:N0} ₽)";
                        CanConfirmListing = canAffordDelta;
                    }
                    else
                    {
                        FeePreviewText = preview.CanAfford
                            ? $"{preview.Fee:N0} ₽"
                            : $"{preview.Fee:N0} ₽ (INSUFFICIENT ROUBLES)";
                        FeePreviewBrush = preview.CanAfford ? UiBrushes.Amber : UiBrushes.Red;
                        NetProceedsText = $"{net:N0} ₽ (gross {gross:N0} ₽)";
                        CanConfirmListing = preview.CanAfford;
                    }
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
        if (SelectedStashItem is null && EditingListing is null) return;

        if (!long.TryParse(ListPriceText.Replace(",", "").Trim(), out var price) || price <= 0 ||
            !int.TryParse(ListQuantityText.Trim(), out var qty) || qty <= 0)
        {
            ModalErrorText = "Please enter a valid price and quantity.";
            return;
        }

        try
        {
            CanConfirmListing = false;
            if (EditingListing is not null)
            {
                var listing = EditingListing;
                var resp = await _api.UpdateListingAsync(listing.Id, price, qty);
                Roubles = resp.SellerRoubles;
                CloseListModal();

                var feeMsg = resp.FeeDelta > 0
                    ? $"fee +{resp.FeeDelta:N0} ₽"
                    : resp.FeeDelta < 0
                        ? $"fee refunded {-resp.FeeDelta:N0} ₽"
                        : "fee unchanged";
                SetStatus(
                    $"UPDATED {qty}x {listing.ItemName} @ {price:N0} ₽ ({feeMsg})",
                    UiBrushes.Gold);
            }
            else
            {
                var item = SelectedStashItem!;
                var resp = await _api.CreateListingAsync(item.ItemId, price, qty, item.FoundInRaid);
                Roubles = resp.SellerRoubles;
                CloseListModal();

                SetStatus(
                    $"LISTED {qty}x {item.ItemName} @ {price:N0} ₽ (fee paid: {resp.Listing.FeePaid:N0} ₽)",
                    UiBrushes.Gold);
            }

            await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync());
        }
        catch (MarketApiException ex)
        {
            ModalErrorText = ex.Message;
            CanConfirmListing = true;
        }
        catch (Exception ex)
        {
            ModalErrorText = $"Error saving offer: {ex.Message}";
            CanConfirmListing = true;
        }
    }

    [RelayCommand]
    public async Task CancelListingAsync(ListingDto? listing)
    {
        if (listing is null) return;

        try
        {
            var resp = await _api.CancelListingAsync(listing.Id);
            Roubles = resp.SellerRoubles;
            SetStatus(
                $"CANCELLED {resp.CancelledQuantity}x {listing.ItemName} — returned to stash (fee refund: {resp.FeeRefund:N0} ₽, penalty: {resp.CancellationFee:N0} ₽)",
                UiBrushes.Amber);

            await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync());
        }
        catch (MarketApiException ex)
        {
            SetStatus($"Cancel rejected: {ex.Message}", UiBrushes.Red);
        }
        catch (Exception ex)
        {
            SetStatus($"Network error cancelling offer: {ex.Message}", UiBrushes.Red);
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
            if (AutoRefreshEnabled && (ev.Event is "NEW_LISTING" or "ITEM_SOLD" or "LISTING_UPDATED" or "LISTING_CANCELLED"))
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
            "LISTING_UPDATED" => new ActivityLogEntry
            {
                Time = time,
                Tag = "EDIT",
                TagBrush = UiBrushes.Gold,
                Message = $"{ev.SellerUsername} updated {ev.Quantity}x {ev.ItemName} ({ev.PreviousPrice:N0} ₽ → {ev.PricePerUnit:N0} ₽)",
                MessageBrush = UiBrushes.Bone
            },
            "LISTING_CANCELLED" => new ActivityLogEntry
            {
                Time = time,
                Tag = "CANCEL",
                TagBrush = UiBrushes.Muted,
                Message = $"{ev.SellerUsername} cancelled {ev.CancelledQuantity}x {ev.ItemName} @ {ev.PricePerUnit:N0} ₽",
                MessageBrush = UiBrushes.Muted
            },
            "DROP_CLAIMED" => new ActivityLogEntry
            {
                Time = time,
                Tag = ev.IsBot ? "BOT DROP" : "DROP!",
                TagBrush = ev.IsBot ? UiBrushes.Blue : UiBrushes.Green,
                Message = $"{ev.Username} claimed {ev.DropCount}x free drop(s): {ev.ItemsSummary}",
                MessageBrush = ev.IsBot ? UiBrushes.Bone : UiBrushes.Green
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

    [RelayCommand]
    public async Task ChangeUsernameAsync()
    {
        if (!IsLoggedIn)
            return;

        var desired = SettingsNewUsername.Trim();
        if (string.IsNullOrWhiteSpace(desired))
        {
            SettingsUsernameFeedback = "Username cannot be blank.";
            SettingsUsernameFeedbackBrush = UiBrushes.Red;
            return;
        }

        if (string.Equals(desired, Username, StringComparison.Ordinal))
        {
            SettingsUsernameFeedback = "New username is identical to your current username.";
            SettingsUsernameFeedbackBrush = UiBrushes.Amber;
            return;
        }

        try
        {
            IsUpdatingUsername = true;
            SettingsUsernameFeedback = "";

            var resp = await _api.UpdateUsernameAsync(desired);
            Session.CurrentUser = resp.User;
            Username = resp.User.Username;
            SettingsNewUsername = resp.User.Username;
            LoginUsernameInput = resp.User.Username;
            DeleteConfirmUsernameInput = "";

            SettingsUsernameFeedback = $"Username changed to '{Username}'.";
            SettingsUsernameFeedbackBrush = UiBrushes.Green;
            SetStatus($"Username updated to '{Username}'.", UiBrushes.Green);

            await Task.WhenAll(RefreshListingsAsync(), RefreshStashAsync());
        }
        catch (MarketApiException ex)
        {
            SettingsUsernameFeedback = ex.Message;
            SettingsUsernameFeedbackBrush = UiBrushes.Red;
        }
        catch (Exception ex)
        {
            SettingsUsernameFeedback = $"Connection error: {ex.Message}";
            SettingsUsernameFeedbackBrush = UiBrushes.Red;
        }
        finally
        {
            IsUpdatingUsername = false;
        }
    }

    public async Task LoadProfilePictureAsync(UserDto? user = null)
    {
        if (!IsLoggedIn)
        {
            ProfilePictureBitmap = null;
            ProfilePictureStorageBadge = "NONE";
            return;
        }

        var targetUser = user ?? Session.CurrentUser;
        if (targetUser is null || string.IsNullOrWhiteSpace(targetUser.ProfilePictureUrl))
        {
            ProfilePictureBitmap = null;
            ProfilePictureStorageBadge = "NONE";
            return;
        }

        try
        {
            var bytes = await _api.GetProfilePictureBytesAsync();
            if (bytes is null || bytes.Length == 0)
            {
                ProfilePictureBitmap = null;
                ProfilePictureStorageBadge = "NONE";
                return;
            }

            using var ms = new MemoryStream(bytes);
            ProfilePictureBitmap = new Bitmap(ms);
            ProfilePictureStorageBadge = string.IsNullOrWhiteSpace(targetUser.ProfilePictureStorage)
                ? "LOCAL"
                : targetUser.ProfilePictureStorage.ToUpperInvariant();
        }
        catch
        {
            ProfilePictureBitmap = null;
        }
    }

    public async Task UploadProfilePictureFromFileAsync(string filePath)
    {
        if (!IsLoggedIn || string.IsNullOrWhiteSpace(filePath))
            return;

        try
        {
            IsUpdatingAvatar = true;
            SettingsAvatarFeedback = "";

            var isEdit = HasProfilePicture;
            var resp = await _api.UploadProfilePictureAsync(filePath, isEdit);
            Session.CurrentUser = resp.User;
            await LoadProfilePictureAsync(resp.User);

            var backend = ProfilePictureStorageBadge;
            SettingsAvatarFeedback = isEdit
                ? $"Profile picture updated (stored via {backend})."
                : $"Profile picture added (stored via {backend}).";
            SettingsAvatarFeedbackBrush = UiBrushes.Green;
            SetStatus($"Profile picture saved ({backend}).", UiBrushes.Green);
        }
        catch (MarketApiException ex)
        {
            SettingsAvatarFeedback = ex.Message;
            SettingsAvatarFeedbackBrush = UiBrushes.Red;
        }
        catch (Exception ex)
        {
            SettingsAvatarFeedback = $"Upload error: {ex.Message}";
            SettingsAvatarFeedbackBrush = UiBrushes.Red;
        }
        finally
        {
            IsUpdatingAvatar = false;
        }
    }

    [RelayCommand]
    public async Task DeleteProfilePictureAsync()
    {
        if (!IsLoggedIn || !HasProfilePicture)
            return;

        try
        {
            IsUpdatingAvatar = true;
            SettingsAvatarFeedback = "";

            var resp = await _api.DeleteProfilePictureAsync();
            Session.CurrentUser = resp.User;
            ProfilePictureBitmap = null;
            ProfilePictureStorageBadge = "NONE";

            SettingsAvatarFeedback = "Profile picture removed.";
            SettingsAvatarFeedbackBrush = UiBrushes.Amber;
            SetStatus("Profile picture removed.", UiBrushes.Amber);
        }
        catch (MarketApiException ex)
        {
            SettingsAvatarFeedback = ex.Message;
            SettingsAvatarFeedbackBrush = UiBrushes.Red;
        }
        catch (Exception ex)
        {
            SettingsAvatarFeedback = $"Delete error: {ex.Message}";
            SettingsAvatarFeedbackBrush = UiBrushes.Red;
        }
        finally
        {
            IsUpdatingAvatar = false;
        }
    }

    [RelayCommand]
    public async Task DeleteAccountAsync()
    {
        if (!IsLoggedIn)
            return;

        if (!string.Equals(DeleteConfirmUsernameInput.Trim(), Username, StringComparison.Ordinal))
        {
            SettingsDeleteFeedback = $"Type your current username '{Username}' to confirm account deletion.";
            SettingsDeleteFeedbackBrush = UiBrushes.Red;
            return;
        }

        try
        {
            IsDeletingAccount = true;
            SettingsDeleteFeedback = "";

            var resp = await _api.DeleteAccountAsync();
            SwitchUser();
            LoginUsernameInput = "";
            SetStatus($"Account '{resp.Username}' has been permanently deleted.", UiBrushes.Amber);

            await RefreshListingsAsync();
        }
        catch (MarketApiException ex)
        {
            SettingsDeleteFeedback = ex.Message;
            SettingsDeleteFeedbackBrush = UiBrushes.Red;
        }
        catch (Exception ex)
        {
            SettingsDeleteFeedback = $"Connection error: {ex.Message}";
            SettingsDeleteFeedbackBrush = UiBrushes.Red;
        }
        finally
        {
            IsDeletingAccount = false;
        }
    }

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
        _dropsTimer.Stop();
        _searchDebounceCts?.Cancel();
        _feeDebounceCts?.Cancel();
        _ws.Dispose();
        _api.Dispose();
    }
}
