# frozen_string_literal: true

require "bigdecimal"
require "uri"

# app/models/setting.rb
#
# Dynamic typed key-value runtime configuration persisted in PostgreSQL so admins
# can tune operational parameters in real time without server redeploys.
class Setting < ApplicationRecord
  KEY_FORMAT = /\A[a-z][a-z0-9_]*(\.[a-z0-9_]+)+\z/

  validates :key,
            presence: true,
            uniqueness: true,
            format: { with: KEY_FORMAT, message: "must use dotted lowercase namespaces (e.g. media.video_crf)" }
  validates :category,
            presence: true,
            inclusion: { in: SettingConstants::Category::ALL }
  validates :value_type,
            presence: true,
            inclusion: { in: SettingConstants::ValueType::ALL }
  validates :label, presence: true
  validates :description, presence: true

  validate :validate_typed_value

  after_commit :clear_settings_cache

  scope :by_category, ->(category) {
    category.present? ? where(category: category) : all
  }
  scope :public_only, -> { where(is_public: true) }
  scope :search_query, ->(query) {
    return all if query.blank?

    term = "%#{sanitize_sql_like(query.to_s.strip)}%"
    where("key ILIKE :q OR label ILIKE :q OR description ILIKE :q", q: term)
  }

  def typed_value
    self.class.cast_value(value_type, value)
  end

  def customized?
    value.to_s != default_value.to_s
  end

  def self.cast_value(value_type, raw_value)
    str = raw_value.to_s

    case value_type
    when SettingConstants::ValueType::INTEGER
      str.strip.empty? ? nil : str.to_i
    when SettingConstants::ValueType::DECIMAL
      str.strip.empty? ? nil : BigDecimal(str).to_f
    when SettingConstants::ValueType::BOOLEAN
      ActiveModel::Type::Boolean.new.cast(raw_value) == true
    else
      str
    end
  rescue ArgumentError
    str
  end

  private

  def validate_typed_value
    raw = value.to_s
    spec = SettingConstants::REGISTRY_BY_KEY[key]

    if allowed_values.present? && !allowed_values.include?(raw)
      errors.add(:value, "must be one of: #{allowed_values.join(', ')}")
      return
    end

    if raw.strip.empty?
      errors.add(:value, "can't be blank") if spec && spec[:required]
      return
    end

    case value_type
    when SettingConstants::ValueType::INTEGER
      unless raw.strip.match?(/\A-?\d+\z/)
        errors.add(:value, "must be a valid whole integer")
        return
      end

      validate_numeric_bounds(raw.strip.to_i, spec)
    when SettingConstants::ValueType::DECIMAL
      begin
        decimal = BigDecimal(raw.strip)
      rescue ArgumentError
        errors.add(:value, "must be a valid decimal number")
        return
      end

      validate_numeric_bounds(decimal, spec)
    when SettingConstants::ValueType::BOOLEAN
      unless %w[true false].include?(raw.strip.downcase)
        errors.add(:value, "must be true or false")
      end
    when SettingConstants::ValueType::URL
      begin
        uri = URI.parse(raw.strip)
        unless uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)
          errors.add(:value, "must be a valid HTTP or HTTPS URL")
        end
      rescue URI::InvalidURIError
        errors.add(:value, "must be a valid HTTP or HTTPS URL")
      end
    end
  end

  def validate_numeric_bounds(number, spec)
    return unless spec

    if spec[:min] && number < spec[:min]
      errors.add(:value, "must be greater than or equal to #{spec[:min]}")
    end
    if spec[:max] && number > spec[:max]
      errors.add(:value, "must be less than or equal to #{spec[:max]}")
    end
  end

  def clear_settings_cache
    SettingService.clear_cache!
  end
end
