# frozen_string_literal: true

# Shared action flow for V1::AssetUploadsController and
# V1::Admin::AssetUploadsController.
#
# Single controller home for all asset uploads: both multi-step direct-to-S3
# presigned sessions (/assets/uploads/*) and single-step server-proxied fallback
# uploads (POST .../assets/uploads), kept intentionally separate from
# AssetsController (which manages stored Asset CRUD, playback, subtitles, and
# admin recycle bin / storage stats). Named AssetUploads* rather than Storage*
# because every endpoint creates, completes, or aborts an Asset domain record
# under ASSETS IAM permissions while StorageService stays an internal adapter.
module DirectAssetUploadable
  extend ActiveSupport::Concern

  # POST /v1/assets/uploads | POST /v1/admin/assets/uploads
  def create_upload
    upload = upload_params
    file = upload[:file]

    if file.blank?
      render_json_response(
        status_code: 422,
        message: proxied_upload_message(:NO_FILE_UPLOADED),
        error: proxied_upload_message(:FILE_REQUIRED)
      )
      return
    end

    max_size_mb = upload_limit_mb(file)
    if file.size > max_size_mb.megabytes
      render_json_response(
        status_code: 422,
        message: proxied_upload_message(:SAVE_FAILED),
        error: proxied_upload_message(:FILE_SIZE_EXCEEDED, limit: max_size_mb)
      )
      return
    end

    return unless authorize_proxied_upload!(upload)

    asset_type = normalize_upload_asset_type(upload[:type].presence || AssetConstants::AssetType::GENERAL)
    assetable_type = upload[:assetable_type].presence
    assetable_id = upload[:assetable_id].presence
    parent_asset_id = upload[:parent_asset_id].presence
    duration_secs = upload[:duration_secs]
    asset_format = determine_asset_format(file)
    title = if admin_upload_namespace?
      upload[:title].presence || (file.respond_to?(:original_filename) ? file.original_filename : nil)
    else
      upload[:title].presence || Asset.clean_title(
        file.respond_to?(:original_filename) ? file.original_filename : nil,
        type: asset_type,
        format: asset_format
      )
    end
    description = upload[:description].presence

    begin
      storage_key = if admin_upload_namespace?
        AssetConstants::AssetName.for_admin(type: asset_type, original_filename: file.original_filename)
      else
        AssetConstants::AssetName.for_user(user_id: current_user.id, type: asset_type, original_filename: file.original_filename)
      end

      result = StorageService::Client.upload(
        file,
        storage_key: storage_key,
        resource_type: determine_resource_type(file),
        metadata: { original_filename: file.original_filename }
      )

      if admin_upload_namespace? && asset_type == AssetConstants::AssetType::THUMBNAIL && parent_asset_id.present?
        parent = Asset.find_by(id: parent_asset_id)
        existing_thumb = parent&.thumbnail
        existing_thumb&.destroy!
      end

      asset = Asset.find_or_initialize_by(storage_key: result[:storage_key])
      return unless verify_proxied_asset_mutable!(asset)

      attrs = {
        name: result[:storage_key],
        title: title,
        description: description,
        url: result[:url],
        type: asset_type,
        format: asset_format,
        metadata: { original_filename: file.original_filename },
        size_bytes: result[:bytes],
        duration_secs: duration_secs,
        source: AssetConstants::AssetSource::UPLOAD,
        assetable_type: assetable_type,
        assetable_id: assetable_id,
        storage_key: result[:storage_key],
        extension: result[:format] || File.extname(filename_for(file)).delete("."),
        status: processing_status_for(file)
      }
      attrs[:parent_asset_id] = parent_asset_id if admin_upload_namespace?
      asset.assign_attributes(attrs)

      if asset.save
        enqueue_media_processing_if_needed(asset)
        if !admin_upload_namespace? &&
            asset.type == AssetConstants::AssetType::AVATAR &&
            asset.assetable_type.to_s.downcase == AssetConstants::AssetName::USER_NAMESPACE &&
            asset.assetable_id.present?
          old_avatars = Asset.where(type: AssetConstants::AssetType::AVATAR, assetable_type: asset.assetable_type, assetable_id: asset.assetable_id)
                             .where.not(id: asset.id)
          Asset.purge_and_destroy_all!(old_avatars)
        end

        success_key = admin_upload_namespace? ? :ASSET_UPLOADED : :UPLOADED
        render_json_response(
          status_code: 201,
          message: proxied_upload_message(success_key),
          data: AssetSerializer.record(asset),
          meta: {
            storage_details: {
              storage_key: result[:storage_key],
              bytes: result[:bytes],
              format: result[:format]
            }
          }
        )
      else
        StorageService::Client.delete(
          result[:storage_key],
          resource_type: result[:resource_type]
        )

        render_json_response(
          status_code: 422,
          message: proxied_upload_message(:SAVE_FAILED),
          error: asset.errors.full_messages.to_sentence
        )
      end
    rescue StorageService::Error => e
      ErrorReporterService.report(e)
      message = proxied_upload_message(:STORAGE_UPLOAD_FAILED)
      render_json_response(
        status_code: 500,
        message: message,
        error: message
      )
    end
  end

  # POST /.../assets/uploads/init
  def create_init
    p = init_params
    result = AssetUploads::DirectUploadService.init!(
      user: current_user,
      filename: p[:filename],
      size_bytes: p[:size_bytes],
      content_type: p[:content_type],
      type: p[:type],
      title: p[:title],
      description: p[:description],
      assetable_type: p[:assetable_type],
      assetable_id: p[:assetable_id],
      parent_asset_id: p[:parent_asset_id],
      duration_secs: p[:duration_secs],
      admin_namespace: admin_upload_namespace?,
      public_host: resolved_public_host
    )

    render_json_response(
      status_code: 201,
      message: asset_message(MessageService::Asset::DIRECT_UPLOAD_INITIALIZED),
      data: init_payload(result[:asset], result[:upload])
    )
  rescue AssetUploads::DirectUploadService::BaseError => e
    render_json_response(status_code: e.status_code, message: e.message, error: e.message)
  rescue StorageService::Error => e
    ErrorReporterService.report(e)
    message = asset_message(MessageService::Asset::STORAGE_UPLOAD_FAILED)
    render_json_response(status_code: 500, message: message, error: message)
  end

  # POST /.../assets/uploads/:id/parts
  def create_parts
    result = AssetUploads::DirectUploadService.presign_parts!(
      asset: @asset,
      part_numbers: parts_params[:part_numbers],
      public_host: resolved_public_host
    )

    render_json_response(
      status_code: 200,
      message: asset_message(MessageService::Asset::DIRECT_UPLOAD_PARTS_SIGNED),
      data: {
        asset_id: @asset.id,
        parts: result[:parts],
        expires_at: result[:expires_at].iso8601
      }
    )
  rescue AssetUploads::DirectUploadService::BaseError => e
    render_json_response(status_code: e.status_code, message: e.message, error: e.message)
  rescue StorageService::Error => e
    ErrorReporterService.report(e)
    message = asset_message(MessageService::Asset::STORAGE_UPLOAD_FAILED)
    render_json_response(status_code: 500, message: message, error: message)
  end

  # POST /.../assets/uploads/:id/complete
  def create_complete
    asset = AssetUploads::DirectUploadService.complete!(
      asset: @asset,
      parts: complete_params[:parts]
    )

    render_json_response(
      status_code: 200,
      message: asset_message(MessageService::Asset::DIRECT_UPLOAD_COMPLETED),
      data: AssetSerializer.record(asset),
      meta: {
        storage_details: {
          storage_key: asset.storage_key,
          bytes: asset.size_bytes,
          format: asset.extension
        }
      }
    )
  rescue AssetUploads::DirectUploadService::BaseError => e
    render_json_response(status_code: e.status_code, message: e.message, error: e.message)
  rescue StorageService::Error => e
    ErrorReporterService.report(e)
    message = asset_message(MessageService::Asset::STORAGE_UPLOAD_FAILED)
    render_json_response(status_code: 500, message: message, error: message)
  end

  # DELETE /.../assets/uploads/:id
  def destroy
    AssetUploads::DirectUploadService.abort!(asset: @asset)
    render_json_response(
      status_code: 200,
      message: asset_message(MessageService::Asset::DIRECT_UPLOAD_ABORTED)
    )
  rescue AssetUploads::DirectUploadService::BaseError => e
    render_json_response(status_code: e.status_code, message: e.message, error: e.message)
  rescue StorageService::Error => e
    ErrorReporterService.report(e)
    message = asset_message(MessageService::Asset::DELETE_FAILED)
    render_json_response(status_code: 500, message: message, error: message)
  end

  def permission_resource
    IamConstants::Resource::ASSETS
  end

  def permission_action
    :create
  end

  private

  def admin_upload_namespace?
    false
  end

  def authorize_proxied_upload!(_upload)
    true
  end

  def verify_proxied_asset_mutable!(_asset)
    true
  end

  def normalize_upload_asset_type(raw_type)
    return raw_type if admin_upload_namespace? || AssetConstants::AssetType::ALL.include?(raw_type)

    Rails.logger.warn(
      "[AssetUploadsController] Normalizing unknown asset type '#{raw_type}' -> general"
    )
    AssetConstants::AssetType::GENERAL
  end

  def upload_params
    params.permit(:file, :type, :assetable_type, :assetable_id, :duration_secs, :title, :description, :parent_asset_id)
  end

  def filename_for(file_or_name)
    file_or_name.respond_to?(:original_filename) ? file_or_name.original_filename.to_s : file_or_name.to_s
  end

  def determine_resource_type(file_or_name)
    ext = File.extname(filename_for(file_or_name)).delete(".").downcase
    AssetConstants::AssetFormat.storage_resource_type(ext)
  end

  def determine_asset_format(file_or_name)
    ext = File.extname(filename_for(file_or_name)).delete(".").downcase
    AssetConstants::AssetFormat.from_extension(ext)
  end

  def upload_limit_mb(file_or_name)
    ext = File.extname(filename_for(file_or_name)).delete(".").downcase
    AssetConstants::AssetFormat.upload_limit_mb(ext)
  end

  def processing_status_for(file)
    if MediaConstants::MEDIA_CONTAINER_ENABLED && file_processable?(file)
      MediaConstants::Status::PENDING
    else
      MediaConstants::Status::READY
    end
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

  def file_processable?(file)
    ext = File.extname(filename_for(file)).delete(".").downcase
    MediaConstants::Processing::ALL_EXTENSIONS.include?(ext)
  end

  def proxied_upload_message(const_name, **options)
    if admin_upload_namespace?
      MessageService::Admin::Asset.t(MessageService::Admin::Asset.const_get(const_name), **options)
    else
      MessageService::Asset.t(MessageService::Asset.const_get(const_name), **options)
    end
  end

  def init_params
    params.permit(
      :filename, :size_bytes, :content_type, :type, :title, :description,
      :assetable_type, :assetable_id, :parent_asset_id, :duration_secs
    )
  end

  def parts_params
    params.permit(part_numbers: [])
  end

  def complete_params
    params.permit(parts: [ :part_number, :etag ])
  end

  def set_asset
    @asset = Asset.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_json_response(status_code: 404, message: asset_message(MessageService::Asset::NOT_FOUND))
  end

  def resolved_public_host
    request.headers[AuthConstants::Headers::FORWARDED_HOST].presence || request.host
  end

  def asset_message(key, **options)
    MessageService::Asset.t(key, **options)
  end

  def init_payload(asset, upload)
    {
      asset: AssetSerializer.record_attributes(asset),
      upload: {
        strategy: upload[:strategy],
        upload_id: upload[:upload_id],
        storage_key: upload[:storage_key],
        content_type: upload[:content_type],
        part_size: upload[:part_size],
        total_parts: upload[:total_parts],
        parts: upload[:parts],
        expires_at: upload[:expires_at].iso8601
      }
    }
  end
end
