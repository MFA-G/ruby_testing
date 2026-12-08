require "test_helper"

module ProfilePictures
  class CacheTest < ActiveSupport::TestCase
    PNG_BYTES = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b.freeze

    test "writes, fetches, and invalidates cached image bytes in Redis" do
      cache = Cache.new(ttl_seconds: 60)
      user_id = 999_000 + rand(1000)
      key = "users/#{user_id}/#{SecureRandom.uuid}.png"

      assert_nil cache.fetch(user_id: user_id, avatar_key: key)

      cache.write(user_id: user_id, avatar_key: key, data: PNG_BYTES, content_type: "image/png")
      hit = cache.fetch(user_id: user_id, avatar_key: key)
      assert_not_nil hit
      assert_equal PNG_BYTES, hit[:data]
      assert_equal "image/png", hit[:content_type]

      cache.invalidate(user_id: user_id, avatar_key: key)
      assert_nil cache.fetch(user_id: user_id, avatar_key: key)
    end

    test "degrades gracefully when Redis raises an error" do
      broken_pool = Object.new
      broken_pool.define_singleton_method(:with) { |&_blk| raise Redis::CannotConnectError, "Redis offline" }

      cache = Cache.new(redis_pool: broken_pool)
      assert_nil cache.fetch(user_id: 1, avatar_key: "k")
      assert_nil cache.write(user_id: 1, avatar_key: "k", data: PNG_BYTES, content_type: "image/png")
      assert_nil cache.invalidate(user_id: 1, avatar_key: "k")
    end
  end
end
