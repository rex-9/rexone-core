# frozen_string_literal: true

# app/controllers/v1/admin/ai/prices_controller.rb
class V1::Admin::Ai::PricesController < V1::ApplicationController
  before_action :set_price, only: %i[show update discard]
  before_action :set_price_including_discarded, only: %i[undiscard destroy]

  # GET /v1/admin/ai/prices
  def index
    filters = index_params
    discarded = filters[:discarded].to_s == "true"
    prices = Ai::PriceService.list(filters.except(:limit, :page, :sort_by, :sort_order))
    prices = if discarded
      sort(prices, columns: SortConstants::Columns::AI_PRICE, default_column: :discarded_at)
    else
      sort(prices, columns: SortConstants::Columns::AI_PRICE)
    end

    pagy, records = pagy(:offset, prices, limit: filters[:limit])
    serialized = Ai::PriceSerializer.collection_pagy(records, pagy)

    render_json_response(
      status_code: 200,
      message: ai_message(MessageService::Ai::PRICES_FETCHED),
      data: serialized[:data],
      meta: serialized[:meta].merge(providers: Ai::Price.kept.distinct.order(:provider).pluck(:provider))
    )
  end

  # GET /v1/admin/ai/prices/:id
  def show
    render_json_response(
      status_code: 200,
      message: ai_message(MessageService::Ai::PRICE_FETCHED),
      data: Ai::PriceSerializer.record(@price)
    )
  end

  # POST /v1/admin/ai/prices
  def create
    price = Ai::PriceService.create!(price_params)

    render_json_response(
      status_code: 201,
      message: ai_message(MessageService::Ai::PRICE_CREATED),
      data: Ai::PriceSerializer.record(price)
    )
  rescue ActiveRecord::RecordInvalid => error
    render_json_response(
      status_code: 422,
      message: ai_message(MessageService::Ai::PRICE_CREATE_FAILED),
      error: error.record.errors.full_messages.to_sentence
    )
  rescue ActiveRecord::RecordNotUnique => error
    render_json_response(
      status_code: 422,
      message: ai_message(MessageService::Ai::PRICE_CREATE_FAILED),
      error: error.message
    )
  end

  # PATCH/PUT /v1/admin/ai/prices/:id
  def update
    price = Ai::PriceService.update!(@price, price_params)

    render_json_response(
      status_code: 200,
      message: ai_message(MessageService::Ai::PRICE_UPDATED),
      data: Ai::PriceSerializer.record(price)
    )
  rescue ActiveRecord::RecordInvalid => error
    render_json_response(
      status_code: 422,
      message: ai_message(MessageService::Ai::PRICE_UPDATE_FAILED),
      error: error.record.errors.full_messages.to_sentence
    )
  rescue ActiveRecord::RecordNotUnique => error
    render_json_response(
      status_code: 422,
      message: ai_message(MessageService::Ai::PRICE_UPDATE_FAILED),
      error: error.message
    )
  end

  # POST /v1/admin/ai/prices/:id/discard
  def discard
    price = Ai::PriceService.discard!(@price)

    render_json_response(
      status_code: 200,
      message: ai_message(MessageService::Ai::PRICE_DELETED),
      data: Ai::PriceSerializer.record(price)
    )
  end

  # POST /v1/admin/ai/prices/:id/undiscard
  def undiscard
    price = Ai::PriceService.undiscard!(@price)

    render_json_response(
      status_code: 200,
      message: ai_message(MessageService::Ai::PRICE_RESTORED),
      data: Ai::PriceSerializer.record(price)
    )
  end

  # DELETE /v1/admin/ai/prices/:id
  def destroy
    Ai::PriceService.destroy!(@price)

    render_json_response(
      status_code: 200,
      message: ai_message(MessageService::Ai::PRICE_DELETED)
    )
  rescue ActiveRecord::RecordNotDestroyed, ActiveRecord::DeleteRestrictionError => error
    render_json_response(
      status_code: 422,
      message: ai_message(MessageService::Ai::PRICE_DELETE_FAILED),
      error: error.message
    )
  end

  # POST /v1/admin/ai/prices/sync
  def update_sync
    report = Ai::PriceSyncService.sync_with_report!

    unless report[:success]
      ErrorReporterService.report(
        StandardError.new("AI price sync failed: #{report[:error]}"),
        context: report
      )
      render_json_response(
        status_code: 502,
        message: ai_message(MessageService::Ai::PRICES_SYNC_FAILED),
        error: report[:error],
        meta: report
      )
      return
    end

    render_json_response(
      status_code: 200,
      message: ai_message(MessageService::Ai::PRICES_SYNCED),
      data: { synced_count: report[:synced_count] },
      meta: report
    )
  end

  private

  def index_params
    params.permit(:discarded, :provider, :search, :sort_by, :sort_order, :limit, :page)
  end

  def set_price
    @price = Ai::PriceService.find(params[:id])
  rescue ActiveRecord::RecordNotFound
    render_json_response(
      status_code: 404,
      message: ai_message(MessageService::Ai::NOT_FOUND),
      error: ai_message(MessageService::Ai::NOT_FOUND)
    )
  end

  def set_price_including_discarded
    @price = Ai::PriceService.find(params[:id], include_discarded: true)
  rescue ActiveRecord::RecordNotFound
    render_json_response(
      status_code: 404,
      message: ai_message(MessageService::Ai::NOT_FOUND),
      error: ai_message(MessageService::Ai::NOT_FOUND)
    )
  end

  def price_params
    params.require(:price).permit(
      :provider,
      :model,
      :currency,
      :input_cost_per_million,
      :cached_cost_per_million,
      :output_cost_per_million
    )
  end

  def ai_message(key, **options)
    MessageService::Ai.t(key, **options)
  end
end
