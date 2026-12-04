export const CATEGORIES = [
  'Medical',
  'Electronics',
  'Barter',
  'Provisions',
  'Ammo',
  'Keys',
];

export const SEARCH_QUERIES = [
  'LEDX',
  'Salewa',
  'Graphics',
  'Bitcoin',
  'Sugar',
  'M855A1',
  'Marked',
  'Moonshine',
];

export const SORT_MODES = ['price_asc', 'price_desc', 'newest'];

export function randomItem(list) {
  return list[Math.floor(Math.random() * list.length)];
}

export function buildQueryString(params) {
  return Object.entries(params)
    .filter(([, value]) => value !== undefined && value !== null && value !== '')
    .map(([key, value]) => `${encodeURIComponent(key)}=${encodeURIComponent(value)}`)
    .join('&');
}

export function buildSessionPayload(username) {
  return JSON.stringify({ username });
}

export function buildBuyPayload(quantity = 1) {
  return JSON.stringify({ quantity });
}

export function buildListingPayload({
  itemId,
  pricePerUnit,
  quantity = 1,
  foundInRaid = true,
}) {
  return JSON.stringify({
    item_id: itemId,
    price_per_unit: pricePerUnit,
    quantity,
    found_in_raid: foundInRaid,
  });
}

export function randomPriceNearBase(basePrice) {
  const factor = 0.85 + Math.random() * 0.35; // 85% - 120% of base price
  return Math.max(1000, Math.round((basePrice * factor) / 100) * 100);
}
