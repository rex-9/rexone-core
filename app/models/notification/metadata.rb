# frozen_string_literal: true

# app/models/notification/metadata.rb
# Deterministic metadata contract for Notification templates.
# Every attribute declared here is a strict subset of UserNotification::Metadata
# so template metadata can be safely forwarded during Notification::DispatchJob.
class Notification
  class Metadata < ApplicationMetadata
    # Originator source label for dispatches created from this template (e.g. "marketing", "admin_portal").
    attribute :source, :string

    # Associated product name for template interpolation and dispatch context.
    attribute :product_name, :string

    # Formatted expiration or renewal date string for template interpolation.
    attribute :active_until, :string

    # Formatted monetary amount for template interpolation.
    attribute :amount, :string

    # ISO currency code (e.g. "USD", "MMK").
    attribute :currency, :string
  end
end
