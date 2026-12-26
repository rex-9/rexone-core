# frozen_string_literal: true

# app/models/user_notification/metadata.rb
# Deterministic metadata contract for UserNotification inbox entries.
class UserNotification
  class Metadata < ApplicationMetadata
    # Notification classification type (e.g. 'asset_compressed', 'payment_succeeded').
    attribute :type, :string

    # Originator source of the notification event ('system', 'stripe', 'worker').
    attribute :source, :string

    # Recipient user's display name.
    attribute :user_name, :string

    # Event timestamp in ISO8601 format (e.g. for sign-in security alerts).
    attribute :time, :string

    # Call-to-action button label when dispatched from a Notification template.
    attribute :cta_text, :string

    # Error description when an async operation fails.
    attribute :error, :string

    # Generated media asset payload list (e.g. TTS speech synthesis outputs).
    attribute :assets

    # Associated product name if transaction-related.
    attribute :product_name, :string

    # Expiration or renewal date string.
    attribute :active_until, :string

    # Formatted monetary amount.
    attribute :amount, :string

    # ISO currency code.
    attribute :currency, :string

    # Correlated asset UUID if media-related.
    attribute :asset_id, :string

    # Processing status string.
    attribute :status, :string

    # Processed file size in bytes.
    attribute :size_bytes, :integer

    # Direct URL to the referenced asset.
    attribute :url, :string

    # Correlated chat message UUID.
    attribute :message_id, :string

    # Array or list of correlated chat message UUIDs.
    attribute :message_ids

    # Correlated chat room UUID.
    attribute :room_id, :string

    # Associated purchase or store order ID.
    attribute :order_id, :string

    # Delivery channel ('socket', 'fcm', 'email').
    attribute :channel, :string

    # Thumbnail preview data or URL.
    attribute :thumbnail

    # Structured target and model deprecation diagnostic fields.
    attribute :target_type, :string
    attribute :provider, :string
    attribute :deprecated_model, :string
    attribute :replacement_model, :string
    attribute :profile_key, :string
    attribute :raw_error, :string
  end
end
