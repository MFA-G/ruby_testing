import http from 'k6/http';
import { check, group, sleep } from 'k6';
import { Counter, Trend } from 'k6/metrics';
import {
  BASE_URL,
  DEFAULT_USERNAME,
  ENABLE_WRITES,
  getHeaders,
  options,
  registerExpectedStatuses,
} from './config.js';
import {
  CATEGORIES,
  SEARCH_QUERIES,
  SORT_MODES,
  buildBuyPayload,
  buildQueryString,
  buildSessionPayload,
  randomItem,
  randomPriceNearBase,
} from './payload.js';

export { options };

const browseDuration = new Trend('market_browse_duration', true);
const stashDuration = new Trend('market_stash_duration', true);
const feePreviewDuration = new Trend('market_fee_preview_duration', true);
const purchaseWins = new Counter('market_purchase_wins');
const purchaseConflicts = new Counter('market_purchase_conflicts');

registerExpectedStatuses();

export function setup() {
  const healthRes = http.get(`${BASE_URL}/up`);
  check(healthRes, {
    'rails /up is 200': (r) => r.status === 200,
  });

  if (healthRes.status !== 200) {
    throw new Error(
      `market_core is not reachable at ${BASE_URL}/up (status: ${healthRes.status})`
    );
  }

  const headers = getHeaders(DEFAULT_USERNAME);

  const sessionRes = http.post(
    `${BASE_URL}/api/session`,
    buildSessionPayload(DEFAULT_USERNAME),
    { headers }
  );
  check(sessionRes, {
    'session initialized': (r) => r.status === 200 || r.status === 201,
  });

  const itemsRes = http.get(`${BASE_URL}/api/items`, { headers });
  let items = [];
  if (itemsRes.status === 200) {
    items = itemsRes.json('items') || [];
  }

  return {
    username: DEFAULT_USERNAME,
    items,
  };
}

export default function (data) {
  const headers = getHeaders(data.username);
  let liveListings = [];

  group('Browse Market Listings', () => {
    const useCategory = Math.random() < 0.5;
    const queryParams = {
      sort: randomItem(SORT_MODES),
      limit: 50,
    };

    if (useCategory) {
      queryParams.category = randomItem(CATEGORIES);
    } else if (Math.random() < 0.5) {
      queryParams.q = randomItem(SEARCH_QUERIES);
    }

    const res = http.get(
      `${BASE_URL}/api/listings?${buildQueryString(queryParams)}`,
      {
        headers,
        tags: { endpoint: 'listings_index' },
      }
    );
    browseDuration.add(res.timings.duration);

    check(res, {
      'GET /api/listings 200': (r) => r.status === 200,
      'listings array present': (r) => Array.isArray(r.json('listings')),
    });

    if (res.status === 200) {
      liveListings = res.json('listings') || [];
    }
  });

  group('Inspect Stash & Fee Preview', () => {
    const stashRes = http.get(`${BASE_URL}/api/stash`, {
      headers,
      tags: { endpoint: 'stash_show' },
    });
    stashDuration.add(stashRes.timings.duration);

    check(stashRes, {
      'GET /api/stash 200': (r) => r.status === 200,
    });

    if (data.items && data.items.length > 0) {
      const item = randomItem(data.items);
      const price = randomPriceNearBase(item.base_price);
      const feeRes = http.get(
        `${BASE_URL}/api/listings/fee_preview?item_id=${item.id}&price_per_unit=${price}&quantity=1`,
        {
          headers,
          tags: { endpoint: 'listings_fee_preview' },
        }
      );
      feePreviewDuration.add(feeRes.timings.duration);

      check(feeRes, {
        'GET /api/listings/fee_preview 200': (r) => r.status === 200,
      });
    }
  });

  group('Recent Transactions Feed', () => {
    const txRes = http.get(`${BASE_URL}/api/transactions?limit=25`, {
      headers,
      tags: { endpoint: 'transactions_index' },
    });

    check(txRes, {
      'GET /api/transactions 200': (r) => r.status === 200,
    });
  });

  if (ENABLE_WRITES && liveListings.length > 0 && Math.random() < 0.25) {
    group('Attempt Purchase (Race Simulation)', () => {
      const candidates = liveListings.filter(
        (l) => l.seller_username !== data.username && l.quantity > 0
      );
      if (candidates.length === 0) {
        return;
      }

      const target = randomItem(candidates);
      const buyRes = http.post(
        `${BASE_URL}/api/listings/${target.id}/buy`,
        buildBuyPayload(1),
        {
          headers,
          tags: { endpoint: 'listings_buy' },
        }
      );

      if (buyRes.status === 200) {
        purchaseWins.add(1);
      } else if (buyRes.status === 409) {
        purchaseConflicts.add(1);
      }

      check(buyRes, {
        'POST /api/listings/:id/buy handled (200/409/422)': (r) =>
          r.status === 200 || r.status === 409 || r.status === 422,
      });
    });
  }

  sleep(0.5 + Math.random() * 1.0);
}
