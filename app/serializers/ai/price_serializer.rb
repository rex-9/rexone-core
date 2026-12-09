# frozen_string_literal: true

class Ai::PriceSerializer < ApplicationSerializer
  attributes :provider,
             :model,
             :currency,
             :created_at,
             :updated_at,
             :discarded_at

  attribute :input_cost_per_million do |price|
    price.input_cost_per_million&.to_f
  end

  attribute :cached_cost_per_million do |price|
    price.cached_cost_per_million&.to_f
  end

  attribute :output_cost_per_million do |price|
    price.output_cost_per_million&.to_f
  end
end
