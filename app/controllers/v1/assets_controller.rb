# app/controllers/v1/assets_controller.rb
class V1::AssetsController < V1::ApplicationController
  skip_before_action :authenticate_user!, only: [ :index, :show ]
  before_action :set_asset, only: [ :show, :update, :destroy, :read_playback, :create_refresh_url ]
  before_action :ensure_asset_ownership!, only: [ :update, :destroy, :create_refresh_url ]

  # GET /v1/assets?type=video&page=1&limit=10
  def index
    filters = filter_params
    assets = Asset.uploaded_complete.includes(:thumbnail, :subtitles)
    assets = assets.where(type: filters[:type]) if filters[:type].present?
    assets = filter_asset_record_scope(assets, filters[:record_scope])
    pagy, records = pagy(:offset, assets, limit: filters[:limit])

    render_json_response(
      status_code: 200,
      message: asset_message(MessageService::Asset::FETCHED),
      **AssetSerializer.collection_pagy(records, pagy)
    )
  end

  # GET /assets/:id
  def show
    render_json_response(
      status_code: 200,
      message: asset_message(MessageService::Asset::FETCHED_ONE),
      data: AssetSerializer.record(@asset)
    )
  end

  # GET /v1/assets/:id/playback
  def read_playback
    unless @asset.playable_format?
      message = asset_message(MessageService::Asset::PLAYBACK_UNSUPPORTED)
      render_json_response(status_code: 422, message: message, error: message)
      return
    end

    unless @asset.storage_key.present?
      message = asset_message(MessageService::Asset::PLAYBACK_STORAGE_MISSING)
      render_json_response(status_code: 422, message: message, error: message)
      return
    end

    unless @asset.playable_status?
      message = asset_message(MessageService::Asset::PLAYBACK_NOT_READY)
      render_json_response(status_code: 409, message: message, error: message)
      return
    end

    public_host = request.headers[AuthConstants::Headers::FORWARDED_HOST].presence || request.host
    delivery = StorageService::Client.playback_url(
      @asset,
      expires_in: MediaConstants.playback_url_ttl,
      public_host: public_host
    )

    render_json_response(
      status_code: 200,
      message: asset_message(MessageService::Asset::PLAYBACK_READY),
      data: playback_payload(@asset, delivery, public_host: public_host)
    )
  rescue StorageService::Error => e
    Rails.logger.error("[AssetsController] Playback URL failed for asset #{@asset&.id}: #{e.class}")
    ErrorReporterService.report(e, context: { asset_id: @asset&.id })
    message = asset_message(MessageService::Asset::PLAYBACK_STORAGE_FAILED)
    render_json_response(status_code: 503, message: message, error: message)
  end

  # GET /v1/assets/:id/subtitles/:subtitle_id
  # Fallback HTTP streaming endpoint for external players (VLC, native mobile)
  # or when in-memory subtitle content is not embedded in the playback JSON.
  # Automatically normalizes SRT subtitles to standard WebVTT format.
  def read_subtitle
    set_asset
    return unless @asset

    subtitle = @asset.subtitles.find(params.permit(:subtitle_id)[:subtitle_id])
    content = StorageService::Client.download(subtitle.storage_key)

    vtt_content = convert_to_vtt(content)
    send_data vtt_content, type: "text/vtt; charset=utf-8", disposition: "inline"
  rescue ActiveRecord::RecordNotFound
    render_json_response(
      status_code: 404,
      message: asset_message(MessageService::Asset::NOT_FOUND)
    )
  rescue StorageService::Error => e
    Rails.logger.error("[AssetsController] Subtitle download failed: #{e.message}")
    ErrorReporterService.report(e, context: { asset_id: @asset&.id })
    render_json_response(
      status_code: 503,
      message: asset_message(MessageService::Asset::STORAGE_UPLOAD_FAILED)
    )
  end

  # POST /assets
  def create
    asset = Asset.new(asset_params)

    if asset.save
      render_json_response(
        status_code: 201,
        message: asset_message(MessageService::Asset::CREATED),
        data: AssetSerializer.record(asset)
      )
    else
      render_json_response(
        status_code: 422,
        message: asset_message(MessageService::Asset::CREATE_FAILED),
        error: asset.errors.full_messages.to_sentence
      )
    end
  end

  # PUT /assets/:id
  def update
    if @asset.update(asset_params)
      render_json_response(
        status_code: 200,
        message: asset_message(MessageService::Asset::UPDATED),
        data: AssetSerializer.record(@asset)
      )
    else
      render_json_response(
        status_code: 422,
        message: asset_message(MessageService::Asset::UPDATE_FAILED),
        error: @asset.errors.full_messages.to_sentence
      )
    end
  end

  # DELETE /assets/:id
  def destroy
    @asset.destroy!

    render_json_response(
      status_code: 200,
      message: asset_message(MessageService::Asset::DELETED)
    )
  rescue ActiveRecord::RecordNotDestroyed => e
    render_json_response(
      status_code: 422,
      message: asset_message(MessageService::Asset::DELETE_FAILED),
      error: e.message
    )
  end

  # POST /assets/:id/refresh_url
  def create_refresh_url
    if @asset.refresh_url
      render_json_response(
        status_code: 200,
        message: asset_message(MessageService::Asset::URL_REFRESHED),
        data: AssetSerializer.record(@asset.reload)
      )
    else
      render_json_response(
        status_code: 422,
        message: asset_message(MessageService::Asset::URL_REFRESH_FAILED)
      )
    end
  end

  # GET /assets/list
  def read_list
    prefix = list_params[:prefix].to_s
    assets = StorageService::Client.list(prefix)

    render_json_response(
      status_code: 200,
      message: asset_message(MessageService::Asset::STORAGE_LISTED),
      data: assets
    )
  rescue StorageService::Error => e
    ErrorReporterService.report(e, context: { prefix: prefix })
    render_json_response(
      status_code: 500,
      message: asset_message(MessageService::Asset::STORAGE_LIST_FAILED),
      error: e.message
    )
  end

  private

  def filter_params
    params.permit(:type, :limit, :record_scope)
  end

  def list_params
    params.permit(:prefix)
  end

  def asset_message(key, **options)
    MessageService::Asset.t(key, **options)
  end

  def set_asset
    @asset = Asset.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_json_response(
      status_code: 404,
      message: asset_message(MessageService::Asset::NOT_FOUND)
    )
  end

  def ensure_asset_ownership!
    return if @asset&.owned_by?(current_user)

    render_json_response(
      status_code: 404,
      message: asset_message(MessageService::Asset::NOT_FOUND)
    )
  end

  def asset_params
    params.require(:asset).permit(:name, :title, :description, :url, :type, :format, :extension, :size_bytes, :duration_secs, :source, :assetable_type, :assetable_id)
  end

  def filter_asset_record_scope(scope, record_scope = filter_params[:record_scope])
    case record_scope.presence
    when AssetConstants::RecordScope::CHILDREN
      scope.where.not(parent_asset_id: nil)
    when AssetConstants::RecordScope::ALL
      scope
    else
      scope.where(parent_asset_id: nil)
    end
  end

  def playback_payload(asset, delivery, public_host: nil)
    subtitles_list = asset.subtitles.map do |subtitle|
      content = begin
        StorageService::Client.download(subtitle.storage_key)
      rescue => e
        Rails.logger.warn("[AssetsController] Could not pre-fetch subtitle #{subtitle.id}: #{e.message}")
        nil
      end

      data = AssetSerializer.record_attributes(subtitle)
      # FAST PATH (In-Memory): Pre-fetched subtitle string for zero-latency, zero-CORS browser playback
      data[:content] = content if content.present?
      # FALLBACK PATH (HTTP Endpoint): Streaming route for external players or when content is omitted
      data[:core_url] = "/v1/assets/#{asset.id}/subtitles/#{subtitle.id}"
      data
    end

    {
      asset_id: asset.id,
      delivery: {
        type: delivery.fetch(:type),
        url: delivery.fetch(:url),
        expires_at: delivery.fetch(:expires_at).iso8601
      },
      media: {
        content_type: asset.mime_type,
        format: asset.extension,
        size_bytes: asset.size_bytes,
        duration_secs: asset.duration_secs,
        thumbnail: AssetSerializer.record_attributes(asset.thumbnail),
        subtitles: subtitles_list
      }
    }
  end

  # Normalizes SRT / VTT subtitle strings into standard WebVTT format for browser players
  def convert_to_vtt(content)
    return "" if content.blank?

    trimmed = content.sub(/\A\xEF\xBB\xBF/, "").strip
    return trimmed if trimmed.start_with?("WEBVTT")

    normalized = trimmed
      .gsub(/\r\n?/, "\n")
      .gsub(/(?:(\d{1,2}):)?(\d{2}):(\d{2}),(\d{3})/) do
        hours = Regexp.last_match(1) ? Regexp.last_match(1).rjust(2, "0") : "00"
        "#{hours}:#{Regexp.last_match(2)}:#{Regexp.last_match(3)}.#{Regexp.last_match(4)}"
      end

    "WEBVTT\n\n#{normalized}"
  end
end
