require "base64"
require "json"

module ProfilePictures
  # Read-through Redis cache for user profile picture bytes.
  # Keyed by user_id + avatar_key so edits naturally avoid stale reads,
  # while explicit invalidation keeps Redis clean on edit/delete.
  class Cache
    DEFAULT_TTL_SECONDS = 3600

    def initialize(redis_pool: REDIS_POOL, ttl_seconds: nil)
      @redis_pool = redis_pool
      @ttl_seconds = ttl_seconds || Integer(ENV.fetch("PROFILE_PICTURE_CACHE_TTL", DEFAULT_TTL_SECONDS))
    end

    def fetch(user_id:, avatar_key:)
      return nil if user_id.blank? || avatar_key.blank?

      raw = @redis_pool.with { |redis| redis.get(cache_key(user_id, avatar_key)) }
      return nil if raw.nil?

      parsed = JSON.parse(raw)
      {
        data: Base64.strict_decode64(parsed.fetch("data_b64")),
        content_type: parsed.fetch("content_type")
      }
    rescue StandardError => e
      Rails.logger.warn("[ProfilePictures::Cache] Redis fetch failed: #{e.class}: #{e.message}")
      nil
    end

    def write(user_id:, avatar_key:, data:, content_type:)
      return if user_id.blank? || avatar_key.blank? || data.blank?

      payload = JSON.generate(
        content_type: content_type,
        data_b64: Base64.strict_encode64(data)
      )
      @redis_pool.with { |redis| redis.set(cache_key(user_id, avatar_key), payload, ex: @ttl_seconds) }
    rescue StandardError => e
      Rails.logger.warn("[ProfilePictures::Cache] Redis write failed: #{e.class}: #{e.message}")
      nil
    end

    def invalidate(user_id:, avatar_key:)
      return if user_id.blank? || avatar_key.blank?

      @redis_pool.with { |redis| redis.del(cache_key(user_id, avatar_key)) }
    rescue StandardError => e
      Rails.logger.warn("[ProfilePictures::Cache] Redis invalidate failed: #{e.class}: #{e.message}")
      nil
    end

    private

    def cache_key(user_id, avatar_key)
      "profile_picture:#{user_id}:#{avatar_key}"
    end
  end
end
