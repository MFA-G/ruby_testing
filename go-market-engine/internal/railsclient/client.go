package railsclient

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"tarkov-market/go-market-engine/internal/models"
)

// APIError represents a structured non-2xx JSON response returned by market_core.
type APIError struct {
	StatusCode int
	Code       string `json:"error"`
	Message    string `json:"message"`
}

func (e *APIError) Error() string {
	return fmt.Sprintf("rails api %d (%s): %s", e.StatusCode, e.Code, e.Message)
}

// Client is a concurrency-safe HTTP client shared by all bot goroutines.
// Think of this like a preconfigured axios.create({ baseURL }) instance with keep-alive pooling.
type Client struct {
	baseURL    string
	httpClient *http.Client
}

func New(baseURL string) *Client {
	transport := &http.Transport{
		MaxIdleConns:        100,
		MaxIdleConnsPerHost: 64,
		IdleConnTimeout:     60 * time.Second,
	}

	return &Client{
		baseURL: strings.TrimRight(baseURL, "/"),
		httpClient: &http.Client{
			Timeout:   8 * time.Second,
			Transport: transport,
		},
	}
}

func (c *Client) GetItems(ctx context.Context) ([]models.Item, error) {
	var resp models.ItemsResponse
	if err := c.doJSON(ctx, http.MethodGet, "/api/items", "", nil, &resp); err != nil {
		return nil, err
	}
	return resp.Items, nil
}

func (c *Client) GetBots(ctx context.Context) ([]models.Bot, error) {
	var resp models.BotsResponse
	if err := c.doJSON(ctx, http.MethodGet, "/api/bots", "", nil, &resp); err != nil {
		return nil, err
	}
	return resp.Bots, nil
}

func (c *Client) GetListings(ctx context.Context, itemID int64, limit int) ([]models.Listing, error) {
	q := url.Values{}
	if itemID > 0 {
		q.Set("item_id", strconv.FormatInt(itemID, 10))
	}
	if limit > 0 {
		q.Set("limit", strconv.Itoa(limit))
	}

	path := "/api/listings"
	if encoded := q.Encode(); encoded != "" {
		path += "?" + encoded
	}

	var resp models.ListingsResponse
	if err := c.doJSON(ctx, http.MethodGet, path, "", nil, &resp); err != nil {
		return nil, err
	}
	return resp.Listings, nil
}

func (c *Client) CreateListing(ctx context.Context, username string, req models.CreateListingRequest) (*models.CreateListingResponse, error) {
	var resp models.CreateListingResponse
	if err := c.doJSON(ctx, http.MethodPost, "/api/listings", username, req, &resp); err != nil {
		return nil, err
	}
	return &resp, nil
}

func (c *Client) BuyListing(ctx context.Context, username string, listingID int64, quantity int) (*models.BuyListingResponse, error) {
	path := fmt.Sprintf("/api/listings/%d/buy", listingID)
	var body any
	if quantity > 0 {
		body = models.BuyListingRequest{Quantity: quantity}
	}

	var resp models.BuyListingResponse
	if err := c.doJSON(ctx, http.MethodPost, path, username, body, &resp); err != nil {
		return nil, err
	}
	return &resp, nil
}

func (c *Client) RestockBots(ctx context.Context) error {
	return c.doJSON(ctx, http.MethodPost, "/api/bots/restock", "", nil, nil)
}

func (c *Client) ClaimDrops(ctx context.Context, username string, claimAll bool) (*models.ClaimDropsResponse, error) {
	req := models.ClaimDropsRequest{ClaimAll: claimAll}
	if !claimAll {
		req.Count = 1
	}

	var resp models.ClaimDropsResponse
	if err := c.doJSON(ctx, http.MethodPost, "/api/drops/claim", username, req, &resp); err != nil {
		return nil, err
	}
	return &resp, nil
}

func (c *Client) doJSON(ctx context.Context, method, path, username string, payload any, out any) error {
	var bodyReader io.Reader
	if payload != nil {
		data, err := json.Marshal(payload)
		if err != nil {
			return fmt.Errorf("marshal request: %w", err)
		}
		bodyReader = bytes.NewReader(data)
	}

	req, err := http.NewRequestWithContext(ctx, method, c.baseURL+path, bodyReader)
	if err != nil {
		return fmt.Errorf("build request: %w", err)
	}

	req.Header.Set("Accept", "application/json")
	if payload != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if username != "" {
		req.Header.Set("X-Username", username)
	}

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return fmt.Errorf("http %s %s: %w", method, path, err)
	}
	defer resp.Body.Close()

	respBytes, err := io.ReadAll(resp.Body)
	if err != nil {
		return fmt.Errorf("read response: %w", err)
	}

	if resp.StatusCode >= 400 {
		apiErr := &APIError{StatusCode: resp.StatusCode}
		if jsonErr := json.Unmarshal(respBytes, apiErr); jsonErr != nil {
			apiErr.Message = strings.TrimSpace(string(respBytes))
		}
		return apiErr
	}

	if out != nil && len(respBytes) > 0 {
		if err := json.Unmarshal(respBytes, out); err != nil {
			return fmt.Errorf("decode response: %w", err)
		}
	}
	return nil
}
