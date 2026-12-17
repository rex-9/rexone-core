# frozen_string_literal: true

require "securerandom"

module AssetUploads
  # Orchestrates direct-to-object-storage presigned single/multipart uploads so
  # large files bypass reverse-proxy payload limits and Puma request threads.
  class DirectUploadService
    class BaseError < StandardError
      attr_reader :status_code

      def initialize(message, status_code: 422)
        super(message)
        @status_code = status_code
      end
    end

    class UnsupportedError < BaseError
      def initialize(message)
        super(message, status_code: 501)
      end
    end

    class ValidationError < BaseError
      def initialize(message)
        super(message, status_code: 422)
      end
    end

    class StateError < BaseError
      def initialize(message)
        super(message, status_code: 409)
      end
    end

    class << self
      def init!(
        user:,
        filename:,
        size_bytes:,
        content_type: nil,
        type: nil,
        title: nil,
        description: nil,
        assetable_type: nil,
        assetable_id: nil,
        parent_asset_id: nil,
        duration_secs: nil,
        admin_namespace: false,
        public_host: nil
      )
        unless StorageService::Client.supports_direct_upload?
          raise UnsupportedError, MessageService::Asset.t(MessageService::Asset::DIRECT_UPLOAD_UNSUPPORTED)
        end

        clean_name = File.basename(filename.to_s.strip)
        size = size_bytes.to_i
        if clean_name.blank? || !size.positive?
          raise ValidationError, MessageService::Asset.t(MessageService::Asset::DIRECT_UPLOAD_INVALID)
        end

        extension = File.extname(clean_name).delete(".").downcase
        max_size_mb = AssetConstants::AssetFormat.upload_limit_mb(extension)
        if size > max_size_mb.megabytes
          raise ValidationError, MessageService::Asset.t(MessageService::Asset::FILE_SIZE_EXCEEDED, limit: max_size_mb)
        end

        asset_type = type.presence || AssetConstants::AssetType::GENERAL
        unless AssetConstants::AssetType::ALL.include?(asset_type)
          raise ValidationError, MessageService::Asset.t(MessageService::Asset::DIRECT_UPLOAD_INVALID)
        end

        raw_key = build_storage_key(
          user: user,
          asset_type: asset_type,
          filename: clean_name,
          admin_namespace: admin_namespace
        )
        resolved_content_type = content_type.presence || Rack::Mime.mime_type(".#{extension}", "application/octet-stream")
        upload = StorageService::Client.init_direct_upload(
          storage_key: raw_key,
          content_type: resolved_content_type,
          size_bytes: size,
          public_host: public_host
        )

        # Defer replacing an existing thumbnail until complete! so an aborted
        # upload never leaves the parent without its previous thumbnail.
        defer_parent = asset_type == AssetConstants::AssetType::THUMBNAIL &&
          parent_asset_id.present? &&
          Asset.find_by(id: parent_asset_id)&.thumbnail.present?

        asset = Asset.new(
          name: upload[:storage_key],
          title: title.presence || clean_name,
          description: description.presence,
          url: StorageService::Client.url(upload[:storage_key]),
          type: asset_type,
          format: AssetConstants::AssetFormat.from_extension(extension),
          extension: extension.presence,
          size_bytes: size,
          duration_secs: duration_secs.presence&.to_i,
          source: AssetConstants::AssetSource::UPLOAD,
          assetable_type: assetable_type.presence,
          assetable_id: assetable_id.presence,
          parent_asset_id: defer_parent ? nil : parent_asset_id.presence,
          storage_key: upload[:storage_key],
          status: MediaConstants::Status::PENDING,
          created_by_id: user.id,
          metadata: {
            original_filename: clean_name,
            upload_id: upload[:upload_id],
            upload_strategy: upload[:strategy],
            upload_part_size: upload[:part_size],
            upload_total_parts: upload[:total_parts],
            intended_parent_asset_id: defer_parent ? parent_asset_id.to_s : nil
          }.compact
        )

        unless asset.save
          cleanup_failed_init(upload)
          raise ValidationError, asset.errors.full_messages.to_sentence
        end

        { asset: asset, upload: upload }
      end

      def presign_parts!(asset:, part_numbers:, public_host: nil)
        strategy = asset.metadata.upload_strategy.to_s
        raise StateError, MessageService::Asset.t(MessageService::Asset::DIRECT_UPLOAD_NOT_PENDING) if strategy.blank?

        total_parts = [ asset.metadata.upload_total_parts.to_i, 1 ].max
        requested = Array(part_numbers).filter_map do |value|
          num = Integer(value, exception: false)
          num if num && num >= 1 && num <= total_parts
        end.uniq.first(MediaConstants::DirectUpload::MAX_PRESIGNED_PARTS_PER_CALL)

        if requested.empty?
          raise ValidationError, MessageService::Asset.t(MessageService::Asset::DIRECT_UPLOAD_INVALID)
        end

        StorageService::Client.presign_upload_parts(
          storage_key: asset.storage_key,
          upload_id: asset.metadata.upload_id,
          part_numbers: requested,
          content_type: asset.mime_type,
          public_host: public_host
        )
      end

      def complete!(asset:, parts: [])
        strategy = asset.metadata.upload_strategy.to_s
        raise StateError, MessageService::Asset.t(MessageService::Asset::DIRECT_UPLOAD_NOT_PENDING) if strategy.blank?

        normalized_parts = []
        if strategy == MediaConstants::DirectUpload::STRATEGY_MULTIPART
          normalized_parts = normalize_completed_parts(parts, asset.metadata.upload_total_parts.to_i)
        end

        completed = StorageService::Client.complete_direct_upload(
          storage_key: asset.storage_key,
          upload_id: asset.metadata.upload_id,
          parts: normalized_parts
        )

        actual_bytes = completed[:bytes].to_i
        max_size_mb = AssetConstants::AssetFormat.upload_limit_mb(asset.extension)
        if actual_bytes > max_size_mb.megabytes
          StorageService::Client.delete(asset.storage_key) rescue nil
          asset.destroy!
          raise ValidationError, MessageService::Asset.t(MessageService::Asset::FILE_SIZE_EXCEEDED, limit: max_size_mb)
        end

        intended_parent_id = asset.metadata.intended_parent_asset_id.presence
        if intended_parent_id && asset.type == AssetConstants::AssetType::THUMBNAIL
          parent = Asset.find_by(id: intended_parent_id)
          parent&.thumbnail&.destroy!
          asset.parent_asset_id = intended_parent_id
        end

        clean_metadata = asset.metadata.to_h.except(
          "upload_id",
          "upload_strategy",
          "upload_part_size",
          "upload_total_parts",
          "intended_parent_asset_id"
        )
        target_status = final_status_for(asset.extension)

        asset.update!(
          size_bytes: actual_bytes.positive? ? actual_bytes : asset.size_bytes,
          url: completed[:url].presence || asset.url,
          status: target_status,
          metadata: clean_metadata
        )

        replace_previous_user_avatars!(asset)
        enqueue_media_processing_if_needed(asset)
        asset
      end

      def abort!(asset:)
        strategy = asset.metadata.upload_strategy.to_s
        raise StateError, MessageService::Asset.t(MessageService::Asset::DIRECT_UPLOAD_NOT_PENDING) if strategy.blank?

        upload_id = asset.metadata.upload_id.presence
        if upload_id.present? && asset.storage_key.present?
          StorageService::Client.abort_multipart_upload(
            storage_key: asset.storage_key,
            upload_id: upload_id
          )
        end
        asset.destroy!
        true
      end

      def enqueue_media_processing_if_needed(asset)
        return unless asset.status == MediaConstants::Status::PENDING

        if asset.image_convertible?
          Media::ConvertImageJob.perform_later(asset_id: asset.id)
        elsif asset.compressible_video?
          Media::CompressMediaJob.perform_later(asset_id: asset.id)
          Media::GenerateVideoThumbnailJob.perform_later(asset_id: asset.id)
        elsif asset.compressible_image? || asset.compressible_audio?
          Media::CompressMediaJob.perform_later(asset_id: asset.id)
        end
      end

      private

      def build_storage_key(user:, asset_type:, filename:, admin_namespace:)
        candidate = if admin_namespace
          AssetConstants::AssetName.for_admin(type: asset_type, original_filename: filename)
        else
          AssetConstants::AssetName.for_user(user_id: user.id, type: asset_type, original_filename: filename)
        end
        return candidate unless Asset.exists?(storage_key: candidate)

        ext = File.extname(candidate)
        stem = candidate.delete_suffix(ext)
        "#{stem}_#{SecureRandom.hex(3)}#{ext}"
      end

      def cleanup_failed_init(upload)
        return if upload[:upload_id].blank?

        StorageService::Client.abort_multipart_upload(
          storage_key: upload[:storage_key],
          upload_id: upload[:upload_id]
        )
      rescue StandardError
        nil
      end

      def normalize_completed_parts(parts, expected_total)
        parsed = Array(parts).filter_map do |entry|
          next unless entry.respond_to?(:[])

          num = Integer(entry[:part_number] || entry["part_number"], exception: false)
          etag = (entry[:etag] || entry["etag"]).to_s.strip
          next if num.nil? || num < 1 || etag.empty?

          { part_number: num, etag: etag }
        end.uniq { |item| item[:part_number] }

        if parsed.empty? || (expected_total.positive? && parsed.length != expected_total)
          raise ValidationError, MessageService::Asset.t(MessageService::Asset::DIRECT_UPLOAD_INVALID)
        end

        parsed
      end

      def final_status_for(extension)
        ext = extension.to_s.downcase
        if MediaConstants::MEDIA_CONTAINER_ENABLED && MediaConstants::Processing::ALL_EXTENSIONS.include?(ext)
          MediaConstants::Status::PENDING
        else
          MediaConstants::Status::READY
        end
      end

      def replace_previous_user_avatars!(asset)
        return unless asset.type == AssetConstants::AssetType::AVATAR
        return unless asset.assetable_type.to_s.downcase == AssetConstants::AssetName::USER_NAMESPACE
        return if asset.assetable_id.blank?

        old_avatars = Asset.where(
          type: AssetConstants::AssetType::AVATAR,
          assetable_type: asset.assetable_type,
          assetable_id: asset.assetable_id
        ).where.not(id: asset.id)
        Asset.purge_and_destroy_all!(old_avatars)
      end
    end
  end
end
