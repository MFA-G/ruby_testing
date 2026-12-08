require "test_helper"
require "tempfile"

module Api
  class ProfilePicturesControllerTest < ActionDispatch::IntegrationTest
    PNG_BYTES = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b.freeze
    JPEG_BYTES = "\xFF\xD8\xFF\xE0\x00\x10JFIF".b.freeze

    setup do
      @suffix = SecureRandom.hex(4)
      @human = User.create!(username: "pp_human_#{@suffix}", is_bot: false)
      @bot = User.create!(username: "pp_bot_#{@suffix}", is_bot: true, bot_personality: "sniper")
    end

    teardown do
      if @human&.avatar_key.present?
        ProfilePictures::Storage.new.delete(key: @human.avatar_key, storage: @human.avatar_storage)
        ProfilePictures::Cache.new.invalidate(user_id: @human.id, avatar_key: @human.avatar_key)
      end
    end

    test "GET /api/account/profile_picture returns 404 when no picture is set" do
      get "/api/account/profile_picture", headers: { "X-Username" => @human.username }
      assert_response :not_found
    end

    test "POST, GET (with Redis cache), PATCH, and DELETE /api/account/profile_picture lifecycle" do
      # 1. Add (POST)
      post "/api/account/profile_picture",
           params: { file: uploaded_temp_file(PNG_BYTES, "avatar.png", "image/png") },
           headers: { "X-Username" => @human.username }

      assert_response :created
      body = JSON.parse(response.body)
      assert_equal "local", body.dig("user", "profile_picture_storage")
      assert_match %r{\A/api/account/profile_picture\?v=\d+\z}, body.dig("user", "profile_picture_url")

      @human.reload
      first_key = @human.avatar_key
      assert_not_nil first_key

      # 2. GET hits Redis cache
      get "/api/account/profile_picture", headers: { "X-Username" => @human.username }
      assert_response :ok
      assert_equal "HIT", response.headers["X-Cache"]
      assert_equal "image/png", response.content_type
      assert_equal PNG_BYTES, response.body.b

      # 3. GET after Redis invalidation misses cache, reads storage, and re-populates Redis
      ProfilePictures::Cache.new.invalidate(user_id: @human.id, avatar_key: first_key)
      get "/api/account/profile_picture", headers: { "X-Username" => @human.username }
      assert_response :ok
      assert_equal "MISS", response.headers["X-Cache"]
      assert_equal PNG_BYTES, response.body.b

      # 4. Edit (PATCH) replaces image & cleans up old key
      patch "/api/account/profile_picture",
            params: { file: uploaded_temp_file(JPEG_BYTES, "avatar.jpg", "image/jpeg") },
            headers: { "X-Username" => @human.username }

      assert_response :ok
      @human.reload
      assert_not_equal first_key, @human.avatar_key
      assert_equal "image/jpeg", @human.avatar_content_type

      # 5. Delete (DELETE) clears user fields & Redis cache
      delete "/api/account/profile_picture", headers: { "X-Username" => @human.username }
      assert_response :ok
      delete_body = JSON.parse(response.body)
      assert_equal true, delete_body["deleted"]
      assert_nil delete_body.dig("user", "profile_picture_url")

      @human.reload
      assert_nil @human.avatar_key

      get "/api/account/profile_picture", headers: { "X-Username" => @human.username }
      assert_response :not_found
    end

    test "POST /api/account/profile_picture rejects invalid files and bot accounts" do
      post "/api/account/profile_picture",
           params: { file: uploaded_temp_file("not-an-image", "bad.txt", "text/plain") },
           headers: { "X-Username" => @human.username }
      assert_response :unprocessable_content

      post "/api/account/profile_picture",
           params: { file: uploaded_temp_file(PNG_BYTES, "avatar.png", "image/png") },
           headers: { "X-Username" => @bot.username }
      assert_response :forbidden
    end

    test "DELETE /api/account cleans up stored profile picture" do
      post "/api/account/profile_picture",
           params: { file: uploaded_temp_file(PNG_BYTES, "avatar.png", "image/png") },
           headers: { "X-Username" => @human.username }
      assert_response :created

      @human.reload
      avatar_key = @human.avatar_key
      local_root = Rails.application.config_for(:storage).dig(:local, :root)
      assert File.file?(File.join(local_root, avatar_key))

      delete "/api/account", headers: { "X-Username" => @human.username }
      assert_response :ok
      assert_not File.file?(File.join(local_root, avatar_key))
      @human = nil
    end

    private

    def uploaded_temp_file(bytes, filename, content_type)
      tf = Tempfile.new([ "pp_test", File.extname(filename) ], binmode: true)
      tf.write(bytes)
      tf.flush
      tf.rewind
      Rack::Test::UploadedFile.new(tf.path, content_type, true, original_filename: filename)
    end
  end
end
