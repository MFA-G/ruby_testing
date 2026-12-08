require "test_helper"
require "stringio"
require "tmpdir"

module ProfilePictures
  class StorageTest < ActiveSupport::TestCase
    PNG_BYTES = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b.freeze
    JPEG_BYTES = "\xFF\xD8\xFF\xE0\x00\x10JFIF".b.freeze

    setup do
      @tmpdir = Dir.mktmpdir("pp_storage_test")
      @user = User.create!(username: "pp_storage_#{SecureRandom.hex(4)}", is_bot: false)
    end

    teardown do
      FileUtils.rm_rf(@tmpdir)
    end

    test "uploads, fetches, replaces, and deletes locally when S3 is unconfigured" do
      storage = Storage.new(config: { local_root: Pathname.new(@tmpdir), s3: {} })

      first = storage.upload(@user, StringIO.new(PNG_BYTES))
      assert_equal "local", first[:storage]
      assert_equal "image/png", first[:content_type]
      assert File.file?(File.join(@tmpdir, first[:key]))

      @user.update!(avatar_key: first[:key], avatar_content_type: first[:content_type], avatar_storage: first[:storage])
      fetched = storage.fetch(@user)
      assert_equal PNG_BYTES, fetched[:data]
      assert_equal "image/png", fetched[:content_type]

      second = storage.upload(@user, StringIO.new(JPEG_BYTES))
      assert_equal "local", second[:storage]
      assert_equal "image/jpeg", second[:content_type]
      assert_not File.file?(File.join(@tmpdir, first[:key]))
      assert File.file?(File.join(@tmpdir, second[:key]))

      storage.delete(key: second[:key], storage: second[:storage])
      assert_not File.file?(File.join(@tmpdir, second[:key]))
    end

    test "uses S3 when configured and succeeds" do
      s3_objects = {}
      fake_s3 = Object.new
      fake_s3.define_singleton_method(:put_object) do |bucket:, key:, body:, content_type:|
        s3_objects[[ bucket, key ]] = body
      end
      fake_s3.define_singleton_method(:get_object) do |bucket:, key:|
        Struct.new(:body).new(StringIO.new(s3_objects.fetch([ bucket, key ])))
      end
      fake_s3.define_singleton_method(:delete_object) do |bucket:, key:|
        s3_objects.delete([ bucket, key ])
      end

      storage = Storage.new(
        s3_client: fake_s3,
        config: { local_root: Pathname.new(@tmpdir), s3: { bucket: "test-bucket" } }
      )

      uploaded = storage.upload(@user, StringIO.new(PNG_BYTES))
      assert_equal "s3", uploaded[:storage]
      assert_equal PNG_BYTES, s3_objects[[ "test-bucket", uploaded[:key] ]]

      @user.update!(avatar_key: uploaded[:key], avatar_content_type: uploaded[:content_type], avatar_storage: "s3")
      assert_equal PNG_BYTES, storage.fetch(@user)[:data]

      storage.delete(key: uploaded[:key], storage: "s3")
      assert_nil s3_objects[[ "test-bucket", uploaded[:key] ]]
    end

    test "falls back to local disk when S3 upload raises an error" do
      failing_s3 = Object.new
      failing_s3.define_singleton_method(:put_object) { |**| raise RuntimeError, "S3 down" }

      storage = Storage.new(
        s3_client: failing_s3,
        config: { local_root: Pathname.new(@tmpdir), s3: { bucket: "test-bucket" } }
      )

      uploaded = storage.upload(@user, StringIO.new(PNG_BYTES))
      assert_equal "local", uploaded[:storage]
      assert File.file?(File.join(@tmpdir, uploaded[:key]))
    end

    test "rejects empty, non-image, and oversized files" do
      storage = Storage.new(config: { local_root: Pathname.new(@tmpdir), s3: {} })

      assert_raises(Market::Errors::ValidationError) { storage.upload(@user, nil) }
      assert_raises(Market::Errors::ValidationError) { storage.upload(@user, StringIO.new("")) }
      assert_raises(Market::Errors::ValidationError) { storage.upload(@user, StringIO.new("not an image")) }

      oversized = PNG_BYTES + ("A".b * (Storage::MAX_FILE_SIZE + 1))
      assert_raises(Market::Errors::ValidationError) { storage.upload(@user, StringIO.new(oversized)) }
    end
  end
end
