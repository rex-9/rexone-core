# frozen_string_literal: true

# app/controllers/v1/admin/settings_controller.rb
class V1::Admin::SettingsController < V1::ApplicationController
  before_action :set_setting, only: %i[show update update_reset]

  # GET /v1/admin/settings
  def index
    filters = filter_params
    settings = Setting.by_category(filters[:category])
                         .search_query(filters[:search])
    settings = sort(
      settings,
      columns: SortConstants::Columns::SETTING,
      default_direction: SortConstants::Order::ASC
    )
    pagy, records = pagy(settings, limit: filters[:limit])
    serialized = SettingSerializer.collection_pagy(records, pagy)

    render_json_response(
      status_code: 200,
      message: setting_message(MessageService::Setting::FETCHED),
      data: serialized[:data],
      meta: serialized[:meta].merge(
        categories: SettingConstants::Category::ALL,
        integrations: SettingService.integration_statuses
      )
    )
  end

  # GET /v1/admin/settings/:id
  def show
    render_json_response(
      status_code: 200,
      message: setting_message(MessageService::Setting::FETCHED),
      data: SettingSerializer.record(@setting)
    )
  end

  # PUT /v1/admin/settings/:id
  def update
    setting = SettingService.update!(@setting, value: setting_params[:value])

    render_json_response(
      status_code: 200,
      message: setting_message(MessageService::Setting::UPDATED),
      data: SettingSerializer.record(setting)
    )
  rescue ActiveRecord::RecordInvalid => error
    render_json_response(
      status_code: 422,
      message: setting_message(MessageService::Setting::UPDATE_FAILED),
      error: error.record.errors.full_messages.to_sentence
    )
  end

  # POST /v1/admin/settings/:id/reset
  def update_reset
    setting = SettingService.reset!(@setting)

    render_json_response(
      status_code: 200,
      message: setting_message(MessageService::Setting::RESET),
      data: SettingSerializer.record(setting)
    )
  end

  # POST /v1/admin/settings/sync
  def update_sync
    synced_count = SettingService.sync_defaults!
    records = sort(
      Setting.all,
      columns: SortConstants::Columns::SETTING,
      default_direction: SortConstants::Order::ASC
    )

    render_json_response(
      status_code: 200,
      message: setting_message(MessageService::Setting::SYNCED),
      data: SettingSerializer.collection(records),
      meta: {
        synced_count: synced_count,
        categories: SettingConstants::Category::ALL,
        integrations: SettingService.integration_statuses
      }
    )
  end

  private

  def set_setting
    @setting = Setting.find(params.permit(:id)[:id])
  rescue ActiveRecord::RecordNotFound
    render_json_response(
      status_code: 404,
      message: setting_message(MessageService::Setting::NOT_FOUND),
      error: setting_message(MessageService::Setting::NOT_FOUND)
    )
  end

  def filter_params
    params.permit(:category, :search, :limit, :page)
  end

  def setting_params
    params.require(:setting).permit(:value)
  end

  def setting_message(key, **options)
    MessageService::Setting.t(key, **options)
  end
end
