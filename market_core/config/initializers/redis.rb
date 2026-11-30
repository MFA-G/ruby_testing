# Thread-safe Redis connection pool for publishing real-time market events.
# Unlike Node.js (single-threaded event loop), Rails runs on Puma (multi-threaded),
# so borrowing a Redis connection per thread avoids socket contention under bot load.
REDIS_POOL = ConnectionPool.new(
  size: Integer(ENV.fetch("REDIS_POOL_SIZE", ENV.fetch("RAILS_MAX_THREADS", 16))),
  timeout: 5
) do
  Redis.new(url: ENV.fetch("REDIS_URL", "redis://127.0.0.1:6379/0"))
end
