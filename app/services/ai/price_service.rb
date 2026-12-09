# frozen_string_literal: true

module Ai
  # Service layer for querying, managing, and synchronizing AI model pricing records.
  class PriceService
    class << self
      def list(params = {})
        discarded = params[:discarded].to_s == "true"
        scope = discarded ? Ai::Price.with_discarded.discarded : Ai::Price.kept

        if params[:provider].present? && params[:provider] != AiConstants::Filter::ALL
          scope = scope.where(provider: params[:provider].to_s.strip.downcase)
        end

        if params[:search].present?
          pattern = "%#{ActiveRecord::Base.sanitize_sql_like(params[:search].to_s.strip)}%"
          scope = scope.where("provider ILIKE :q OR model ILIKE :q", q: pattern)
        end

        scope
      end

      def find(id, include_discarded: false)
        relation = include_discarded ? Ai::Price.with_discarded : Ai::Price.kept
        relation.find(id)
      end

      def create!(attributes)
        attrs = normalize_attributes(attributes)
        existing = Ai::Price.with_discarded.find_by(provider: attrs[:provider], model: attrs[:model])

        if existing&.discarded?
          existing.undiscard!
          existing.update!(attrs)
          return existing
        end

        Ai::Price.create!(attrs)
      end

      def update!(price, attributes)
        attrs = normalize_attributes(attributes)
        price.update!(attrs)
        price
      end

      def discard!(price)
        price.discard!
        price
      end

      def undiscard!(price)
        price.undiscard!
        price
      end

      def destroy!(price)
        price.destroy!
      end

      def sync!
        Ai::PriceSyncService.sync!.to_i
      end

      private

      def normalize_attributes(attributes)
        attrs = attributes.to_h.symbolize_keys
        attrs[:provider] = attrs[:provider].to_s.strip.downcase if attrs.key?(:provider)
        attrs[:model] = attrs[:model].to_s.strip if attrs.key?(:model)
        attrs[:currency] = attrs[:currency].to_s.strip.downcase if attrs.key?(:currency)
        attrs
      end
    end
  end
end
