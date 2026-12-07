# frozen_string_literal: true

require "administrate/base_dashboard"

class SettingDashboard < Administrate::BaseDashboard
  ATTRIBUTE_TYPES = {
    id: Field::String,
    key: Field::String,
    category: Field::Select.with_options(searchable: false, collection: SettingConstants::Category::ALL),
    label: Field::String,
    description: Field::Text,
    value_type: Field::Select.with_options(searchable: false, collection: SettingConstants::ValueType::ALL),
    value: Field::Text,
    default_value: Field::Text,
    allowed_values: Field::String.with_options(searchable: false),
    is_public: Field::Boolean,
    created_by_id: Field::String,
    creator: Field::BelongsTo.with_options(class_name: "User"),
    updated_by_id: Field::String,
    updater: Field::BelongsTo.with_options(class_name: "User"),
    discarded_by_id: Field::String,
    discarder: Field::BelongsTo.with_options(class_name: "User"),
    undiscarded_by_id: Field::String,
    undiscarder: Field::BelongsTo.with_options(class_name: "User"),
    discarded_at: Field::DateTime,
    undiscarded_at: Field::DateTime,
    created_at: Field::DateTime,
    updated_at: Field::DateTime
  }.freeze

  COLLECTION_ATTRIBUTES = %i[
    key
    category
    label
    value_type
    value
    is_public
    updated_at
  ].freeze

  SHOW_PAGE_ATTRIBUTES = %i[
    id
    key
    category
    label
    description
    value_type
    value
    default_value
    allowed_values
    is_public
    created_by_id
    creator
    updated_by_id
    updater
    created_at
    updated_at
  ].freeze

  FORM_ATTRIBUTES = %i[
    value
    label
    description
    is_public
  ].freeze

  COLLECTION_FILTERS = {}.freeze

  def display_resource(setting)
    setting.key
  end
end
