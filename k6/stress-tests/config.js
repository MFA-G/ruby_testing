import http from 'k6/http';

export const BASE_URL = __ENV.BASE_URL || 'http://127.0.0.1:3004';
export const GO_ENGINE_URL = __ENV.GO_ENGINE_URL || 'http://127.0.0.1:8080';
export const DEFAULT_USERNAME = __ENV.K6_USERNAME || 'player_1';
export const ENABLE_WRITES = __ENV.K6_ENABLE_WRITES === 'true';

const PROFILES = {
  smoke: {
    stages: [
      { duration: '10s', target: 2 },
      { duration: '10s', target: 0 },
    ],
  },
  load: {
    stages: [
      { duration: '20s', target: 15 },
      { duration: '40s', target: 15 },
      { duration: '20s', target: 0 },
    ],
  },
  stress: {
    stages: [
      { duration: '20s', target: 10 },
      { duration: '30s', target: 30 },
      { duration: '30s', target: 60 },
      { duration: '20s', target: 0 },
    ],
  },
  spike: {
    stages: [
      { duration: '10s', target: 5 },
      { duration: '10s', target: 80 },
      { duration: '30s', target: 80 },
      { duration: '15s', target: 0 },
    ],
  },
};

const selectedProfile = (__ENV.K6_PROFILE || 'stress').toLowerCase();
const activeProfile = PROFILES[selectedProfile] || PROFILES.stress;

export const options = {
  stages: activeProfile.stages,
  thresholds: {
    http_req_duration: ['p(95)<500', 'p(99)<1000'],
    http_req_failed: ['rate<0.02'],
    checks: ['rate>0.98'],
  },
};

export function getHeaders(username = DEFAULT_USERNAME) {
  return {
    'Content-Type': 'application/json',
    'X-Username': username,
  };
}

/**
 * Mark 409 (listing already sniped/sold) as an expected status during
 * concurrent purchase tests so k6's built-in http_req_failed only counts
 * unexpected errors.
 */
export function registerExpectedStatuses() {
  http.setResponseCallback(
    http.expectedStatuses({ min: 200, max: 399 }, 409)
  );
}
