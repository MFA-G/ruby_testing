using System.Net.Http.Json;
using System.Text.Json;
using MarketClient.Models;

namespace MarketClient.Services;

public sealed class MarketApiException : Exception
{
    public int StatusCode { get; }
    public string ErrorCode { get; }

    public MarketApiException(int statusCode, string errorCode, string message)
        : base(message)
    {
        StatusCode = statusCode;
        ErrorCode = errorCode;
    }
}

/// <summary>
/// Typed REST client for market_core (Rails API on :3000).
/// Similar to an axios service wrapper in Node/React, backed by .NET's pooled HttpClient.
/// </summary>
public sealed class MarketApiClient : IDisposable
{
    private readonly HttpClient _http;
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNameCaseInsensitive = true
    };

    public string BaseUrl { get; }
    public string Username { get; private set; }

    public MarketApiClient(string? baseUrl = null, string? username = null)
    {
        BaseUrl = (baseUrl ?? Environment.GetEnvironmentVariable("RAILS_API_URL") ?? "http://127.0.0.1:3000")
            .TrimEnd('/');
        Username = (username ?? Environment.GetEnvironmentVariable("TRADER_USERNAME") ?? "").Trim();

        _http = new HttpClient
        {
            BaseAddress = new Uri(BaseUrl + "/"),
            Timeout = TimeSpan.FromSeconds(8)
        };
        _http.DefaultRequestHeaders.Add("Accept", "application/json");
        if (!string.IsNullOrWhiteSpace(Username))
        {
            _http.DefaultRequestHeaders.Add("X-Username", Username);
        }
    }

    public void SetUsername(string username)
    {
        Username = username.Trim();
        _http.DefaultRequestHeaders.Remove("X-Username");
        if (!string.IsNullOrWhiteSpace(Username))
        {
            _http.DefaultRequestHeaders.Add("X-Username", Username);
        }
    }

    public void ClearUsername()
    {
        Username = "";
        _http.DefaultRequestHeaders.Remove("X-Username");
    }

    public async Task<LoginResponse> LoginAsync(string username, CancellationToken ct = default)
    {
        var resp = await SendAsync<LoginResponse>(
            HttpMethod.Post,
            "api/session",
            new { username = username.Trim() },
            ct);

        SetUsername(resp.User.Username);
        return resp;
    }

    public async Task<UpdateAccountResponse> UpdateUsernameAsync(string newUsername, CancellationToken ct = default)
    {
        var resp = await SendAsync<UpdateAccountResponse>(
            HttpMethod.Patch,
            "api/account",
            new { username = newUsername.Trim() },
            ct);

        SetUsername(resp.User.Username);
        return resp;
    }

    public async Task<DeleteAccountResponse> DeleteAccountAsync(CancellationToken ct = default)
    {
        var resp = await SendAsync<DeleteAccountResponse>(
            HttpMethod.Delete,
            "api/account",
            null,
            ct);

        ClearUsername();
        return resp;
    }

    public async Task<UpdateAccountResponse> UploadProfilePictureAsync(
        string filePath,
        bool isEdit,
        CancellationToken ct = default)
    {
        var method = isEdit ? HttpMethod.Patch : HttpMethod.Post;
        using var req = new HttpRequestMessage(method, "api/account/profile_picture");
        using var form = new MultipartFormDataContent();
        await using var fileStream = File.OpenRead(filePath);
        using var streamContent = new StreamContent(fileStream);
        form.Add(streamContent, "file", Path.GetFileName(filePath));
        req.Content = form;

        using var resp = await _http.SendAsync(req, ct);
        var raw = await resp.Content.ReadAsStringAsync(ct);

        if (!resp.IsSuccessStatusCode)
        {
            ApiErrorResponse? parsed = null;
            try { parsed = JsonSerializer.Deserialize<ApiErrorResponse>(raw, JsonOptions); }
            catch { /* non-JSON error body */ }

            var message = !string.IsNullOrWhiteSpace(parsed?.Message)
                ? parsed.Message
                : $"HTTP {(int)resp.StatusCode} {resp.ReasonPhrase}";

            throw new MarketApiException((int)resp.StatusCode, parsed?.Error ?? "http_error", message);
        }

        return JsonSerializer.Deserialize<UpdateAccountResponse>(raw, JsonOptions)
               ?? throw new InvalidOperationException("Empty JSON response from api/account/profile_picture");
    }

    public async Task<DeleteProfilePictureResponse> DeleteProfilePictureAsync(CancellationToken ct = default)
    {
        return await SendAsync<DeleteProfilePictureResponse>(
            HttpMethod.Delete,
            "api/account/profile_picture",
            null,
            ct);
    }

    public async Task<byte[]?> GetProfilePictureBytesAsync(CancellationToken ct = default)
    {
        using var resp = await _http.GetAsync("api/account/profile_picture", ct);
        if (resp.StatusCode == System.Net.HttpStatusCode.NotFound)
        {
            return null;
        }

        resp.EnsureSuccessStatusCode();
        return await resp.Content.ReadAsByteArrayAsync(ct);
    }

    public async Task<ItemsResponse> GetItemsAsync(CancellationToken ct = default)
    {
        return await SendAsync<ItemsResponse>(HttpMethod.Get, "api/items", null, ct);
    }

    public async Task<ListingsResponse> GetListingsAsync(
        string? category = null,
        string? searchQuery = null,
        string sort = "price_asc",
        int limit = 150,
        CancellationToken ct = default)
    {
        var query = new List<string>
        {
            $"sort={Uri.EscapeDataString(sort)}",
            $"limit={limit}"
        };

        if (!string.IsNullOrWhiteSpace(category) && category != "All")
            query.Add($"category={Uri.EscapeDataString(category)}");

        if (!string.IsNullOrWhiteSpace(searchQuery))
            query.Add($"q={Uri.EscapeDataString(searchQuery.Trim())}");

        var path = $"api/listings?{string.Join("&", query)}";
        return await SendAsync<ListingsResponse>(HttpMethod.Get, path, null, ct);
    }

    public async Task<TransactionsResponse> GetRecentTransactionsAsync(int limit = 25, CancellationToken ct = default)
    {
        return await SendAsync<TransactionsResponse>(HttpMethod.Get, $"api/transactions?limit={limit}", null, ct);
    }

    public async Task<StashResponse> GetStashAsync(CancellationToken ct = default)
    {
        return await SendAsync<StashResponse>(HttpMethod.Get, "api/stash", null, ct);
    }

    public async Task<DropsResponse> GetDropsAsync(CancellationToken ct = default)
    {
        return await SendAsync<DropsResponse>(HttpMethod.Get, "api/drops", null, ct);
    }

    public async Task<ClaimDropsResponse> ClaimDropsAsync(
        int? count = null,
        bool claimAll = false,
        CancellationToken ct = default)
    {
        var payload = new { count, claim_all = claimAll };
        return await SendAsync<ClaimDropsResponse>(HttpMethod.Post, "api/drops/claim", payload, ct);
    }

    public async Task<FeePreviewResponse> GetFeePreviewAsync(
        long itemId,
        long pricePerUnit,
        int quantity,
        CancellationToken ct = default)
    {
        var path = $"api/listings/fee_preview?item_id={itemId}&price_per_unit={pricePerUnit}&quantity={quantity}";
        return await SendAsync<FeePreviewResponse>(HttpMethod.Get, path, null, ct);
    }

    public async Task<CreateListingResponse> CreateListingAsync(
        long itemId,
        long pricePerUnit,
        int quantity,
        bool foundInRaid = true,
        CancellationToken ct = default)
    {
        var payload = new { item_id = itemId, price_per_unit = pricePerUnit, quantity, found_in_raid = foundInRaid };
        return await SendAsync<CreateListingResponse>(HttpMethod.Post, "api/listings", payload, ct);
    }

    public async Task<UpdateListingResponse> UpdateListingAsync(
        long listingId,
        long? pricePerUnit,
        int? quantity,
        CancellationToken ct = default)
    {
        var payload = new { price_per_unit = pricePerUnit, quantity };
        return await SendAsync<UpdateListingResponse>(HttpMethod.Patch, $"api/listings/{listingId}", payload, ct);
    }

    public async Task<CancelListingResponse> CancelListingAsync(
        long listingId,
        CancellationToken ct = default)
    {
        return await SendAsync<CancelListingResponse>(HttpMethod.Delete, $"api/listings/{listingId}", null, ct);
    }

    public async Task<BuyListingResponse> BuyListingAsync(
        long listingId,
        int? quantity = null,
        CancellationToken ct = default)
    {
        object? payload = quantity.HasValue ? new { quantity = quantity.Value } : new { };
        return await SendAsync<BuyListingResponse>(HttpMethod.Post, $"api/listings/{listingId}/buy", payload, ct);
    }

    private async Task<T> SendAsync<T>(HttpMethod method, string path, object? body, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(method, path);
        if (body is not null)
        {
            req.Content = JsonContent.Create(body);
        }

        using var resp = await _http.SendAsync(req, ct);
        var raw = await resp.Content.ReadAsStringAsync(ct);

        if (!resp.IsSuccessStatusCode)
        {
            ApiErrorResponse? parsed = null;
            try { parsed = JsonSerializer.Deserialize<ApiErrorResponse>(raw, JsonOptions); }
            catch { /* non-JSON error body */ }

            var message = !string.IsNullOrWhiteSpace(parsed?.Message)
                ? parsed.Message
                : $"HTTP {(int)resp.StatusCode} {resp.ReasonPhrase}";

            throw new MarketApiException((int)resp.StatusCode, parsed?.Error ?? "http_error", message);
        }

        return JsonSerializer.Deserialize<T>(raw, JsonOptions)
               ?? throw new InvalidOperationException($"Empty JSON response from {path}");
    }

    public void Dispose() => _http.Dispose();
}
