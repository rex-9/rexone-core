# frozen_string_literal: true

FactoryBot.define do
  factory :setting do
    sequence(:key) { |n| "general.sample_setting_#{n}" }
    category { SettingConstants::Category::GENERAL }
    label { "Sample Setting" }
    description { "Runtime configuration setting used in automated specs." }
    value_type { SettingConstants::ValueType::STRING }
    value { "default_value" }
    default_value { "default_value" }
    allowed_values { [] }
    is_public { false }

    trait :public_setting do
      is_public { true }
    end

    trait :boolean_setting do
      value_type { SettingConstants::ValueType::BOOLEAN }
      value { "true" }
      default_value { "true" }
    end

    trait :integer_setting do
      value_type { SettingConstants::ValueType::INTEGER }
      value { "42" }
      default_value { "42" }
    end

    trait :enum_setting do
      value { "alpha" }
      default_value { "alpha" }
      allowed_values { %w[alpha beta] }
    end
  end
end
