# frozen_string_literal: true

require "administrate/base_dashboard"

class Ai::PriceDashboard < Administrate::BaseDashboard
  def display_resource(price)
    input_cost = MoneyService.format_major(price.input_cost_per_million, price.currency, style: :symbol)
    output_cost = MoneyService.format_major(price.output_cost_per_million, price.currency, style: :symbol)
    "#{price.provider.upcase}: #{price.model} (#{input_cost}/#{output_cost} per 1M)"
  end

  ATTRIBUTE_TYPES = {
    id: Field::String,
    provider: Field::String,
    model: Field::String,
    currency: Field::String,
    input_cost_per_million: Field::Number.with_options(decimals: 6, prefix: MoneyService.symbol_for(MoneyService::DEFAULT_CURRENCY)),
    cached_cost_per_million: Field::Number.with_options(decimals: 6, prefix: MoneyService.symbol_for(MoneyService::DEFAULT_CURRENCY)),
    output_cost_per_million: Field::Number.with_options(decimals: 6, prefix: MoneyService.symbol_for(MoneyService::DEFAULT_CURRENCY)),
    created_at: Field::DateTime,
    updated_at: Field::DateTime,
    discarded_at: Field::DateTime
  }.freeze

  COLLECTION_ATTRIBUTES = %i[
    provider
    model
    currency
    input_cost_per_million
    cached_cost_per_million
    output_cost_per_million
    updated_at
  ].freeze

  SHOW_PAGE_ATTRIBUTES = %i[
    id
    provider
    model
    currency
    input_cost_per_million
    cached_cost_per_million
    output_cost_per_million
    created_at
    updated_at
    discarded_at
  ].freeze

  FORM_ATTRIBUTES = %i[
    provider
    model
    currency
    input_cost_per_million
    cached_cost_per_million
    output_cost_per_million
  ].freeze

  COLLECTION_FILTERS = {
    kept: ->(resources) { resources.where(discarded_at: nil) },
    discarded: ->(resources) { resources.where.not(discarded_at: nil) }
  }.freeze
end
