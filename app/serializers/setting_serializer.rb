# frozen_string_literal: true

# app/serializers/setting_serializer.rb
class SettingSerializer < ApplicationSerializer
  attributes :id,
             :key,
             :category,
             :label,
             :description,
             :value_type,
             :value,
             :default_value,
             :allowed_values,
             :is_public,
             :created_at,
             :updated_at

  attribute :typed_value do |setting|
    setting.typed_value
  end

  attribute :customized do |setting|
    setting.customized?
  end
end
