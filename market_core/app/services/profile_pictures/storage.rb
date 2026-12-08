begin
  require "aws-sdk-s3"
rescue LoadError
  # aws-sdk-s3 is optional; when absent, storage falls back to local disk
end
require "fileutils"
require "pathname"
require "securerandom"

module ProfilePictures
  # Handles profile picture upload, retrieval, and deletion with S3 as primary
  # storage and automatic fallback to local disk when S3 is unconfigured or fails.
  class Storage
    MAX_FILE_SIZE = 5 * 1024 * 1024 # 5 MB
    ALLOWED_TYPES = {
      "image/png" => "png",
      "image/jpeg" => "jpg",
      "image/webp" => "webp"
    }.freeze

    def initialize(s3_client: nil, config: nil)
      @config = config || load_config
      @custom_s3_client = s3_client
    end

    def upload(user, uploaded_file)
      data, content_type, ext = extract_and_validate!(uploaded_file)
      key = "users/#{user.id}/#{SecureRandom.uuid}.#{ext}"
      storage = store_object(key: key, data: data, content_type: content_type)

      # Best-effort cleanup of the previous avatar after the new one is safely stored.
      if user.avatar_key.present? && user.avatar_key != key
        delete(key: user.avatar_key, storage: user.avatar_storage)
      end

      {
        key: key,
        content_type: content_type,
        storage: storage,
        data: data
      }
    end

    def fetch(user)
      return nil if user.avatar_key.blank?

      data = if user.avatar_storage == "s3"
               fetch_from_s3(user.avatar_key) || fetch_from_local(user.avatar_key)
             else
               fetch_from_local(user.avatar_key)
             end
      return nil if data.nil?

      {
        data: data,
        content_type: user.avatar_content_type.presence || detect_content_type(data) || "application/octet-stream"
      }
    end

    def delete(key:, storage: nil)
      return if key.blank?

      delete_from_s3(key) if storage == "s3" && s3_configured?
      delete_from_local(key)
    end

    def s3_configured?
      s3_cfg = @config[:s3] || {}
      s3_cfg[:bucket].present? &&
        (
          @custom_s3_client.present? ||
          (defined?(Aws::S3::Client) && s3_cfg[:access_key_id].present? && s3_cfg[:secret_access_key].present?)
        )
    end

    private

    def load_config
      raw = Rails.application.config_for(:storage)
      {
        local_root: Pathname.new(raw.dig(:local, :root).to_s),
        s3: raw[:s3] || {}
      }
    end

    def extract_and_validate!(uploaded_file)
      if uploaded_file.nil? || !uploaded_file.respond_to?(:read)
        raise Market::Errors::ValidationError, "Profile picture file is required."
      end

      uploaded_file.rewind if uploaded_file.respond_to?(:rewind)
      data = uploaded_file.read
      raise Market::Errors::ValidationError, "Profile picture file cannot be empty." if data.blank?

      if data.bytesize > MAX_FILE_SIZE
        raise Market::Errors::ValidationError, "Profile picture exceeds maximum size of 5 MB."
      end

      detected_type = detect_content_type(data)
      if detected_type.nil? || !ALLOWED_TYPES.key?(detected_type)
        raise Market::Errors::ValidationError, "Profile picture must be a PNG, JPEG, or WEBP image."
      end

      [ data.b, detected_type, ALLOWED_TYPES.fetch(detected_type) ]
    end

    def detect_content_type(data)
      bytes = data.b
      return "image/png" if bytes.start_with?("\x89PNG\r\n\x1A\n".b)
      return "image/jpeg" if bytes.start_with?("\xFF\xD8\xFF".b)
      return "image/webp" if bytes.bytesize >= 12 && bytes[0, 4] == "RIFF".b && bytes[8, 4] == "WEBP".b

      nil
    end

    def store_object(key:, data:, content_type:)
      if s3_configured?
        begin
          put_s3_object(key: key, data: data, content_type: content_type)
          return "s3"
        rescue StandardError => e
          if defined?(Aws::S3::Errors::NoSuchBucket) && e.is_a?(Aws::S3::Errors::NoSuchBucket) && @config.dig(:s3, :endpoint).present?
            begin
              s3_client.create_bucket(bucket: s3_bucket)
              put_s3_object(key: key, data: data, content_type: content_type)
              return "s3"
            rescue StandardError => create_err
              Rails.logger.warn("[ProfilePictures::Storage] S3 bucket init/upload failed, falling back to local: #{create_err.class}: #{create_err.message}")
            end
          else
            Rails.logger.warn("[ProfilePictures::Storage] S3 upload failed, falling back to local: #{e.class}: #{e.message}")
          end
        end
      end

      write_to_local(key: key, data: data)
      "local"
    end

    def put_s3_object(key:, data:, content_type:)
      s3_client.put_object(
        bucket: s3_bucket,
        key: key,
        body: data,
        content_type: content_type
      )
    end

    def fetch_from_s3(key)
      return nil unless s3_configured?

      resp = s3_client.get_object(bucket: s3_bucket, key: key)
      resp.body.read.b
    rescue StandardError => e
      Rails.logger.warn("[ProfilePictures::Storage] S3 fetch failed for #{key}: #{e.class}: #{e.message}")
      nil
    end

    def delete_from_s3(key)
      s3_client.delete_object(bucket: s3_bucket, key: key)
    rescue StandardError => e
      Rails.logger.warn("[ProfilePictures::Storage] S3 delete failed for #{key}: #{e.class}: #{e.message}")
      nil
    end

    def write_to_local(key:, data:)
      path = local_path(key)
      FileUtils.mkdir_p(path.dirname)
      File.binwrite(path, data)
    end

    def fetch_from_local(key)
      path = local_path(key)
      return nil unless File.file?(path)

      File.binread(path)
    end

    def delete_from_local(key)
      path = local_path(key)
      File.delete(path) if File.file?(path)
    rescue StandardError => e
      Rails.logger.warn("[ProfilePictures::Storage] Local delete failed for #{key}: #{e.class}: #{e.message}")
      nil
    end

    def local_path(key)
      @config.fetch(:local_root).join(key)
    end

    def s3_bucket
      @config.dig(:s3, :bucket)
    end

    def s3_client
      @s3_client ||= @custom_s3_client || begin
        s3_cfg = @config.fetch(:s3)
        opts = {
          region: s3_cfg[:region].presence || "us-east-1",
          access_key_id: s3_cfg[:access_key_id],
          secret_access_key: s3_cfg[:secret_access_key]
        }
        if s3_cfg[:endpoint].present?
          opts[:endpoint] = s3_cfg[:endpoint]
          opts[:force_path_style] = s3_cfg[:force_path_style] == true
        end
        Aws::S3::Client.new(**opts)
      end
    end
  end
end
