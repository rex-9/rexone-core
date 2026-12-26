# app/models/chat/message.rb
module Chat
  class Message < ApplicationRecord
    self.table_name = "chat_messages"

    STATUSES = {
      queued: AiConstants::ChatStatus::QUEUED,
      processing: AiConstants::ChatStatus::PROCESSING,
      completed: AiConstants::ChatStatus::COMPLETED,
      failed: AiConstants::ChatStatus::FAILED,
      cancelled: AiConstants::ChatStatus::CANCELLED
    }.freeze
    PROCESSING_STATUSES = AiConstants::ChatStatus::PROCESSING_SET

    has_metadata Chat::Message::Metadata

    belongs_to :room, class_name: "Chat::Room", touch: true
    belongs_to :ai_profile, class_name: "Ai::Profile", optional: true
    has_many :assets, as: :assetable, dependent: :nullify
    has_many :ai_runs, class_name: "Ai::Run", foreign_key: :chat_message_id, dependent: :nullify

    validates :role, presence: true, inclusion: { in: [ AiConstants::ChatRole::USER, AiConstants::ChatRole::ASSISTANT ] }
    validates :content, presence: true

    scope :chronological, -> { order(created_at: :asc) }
    scope :recent, -> { order(created_at: :desc).limit(20) }
    scope :user_messages, -> { where(role: AiConstants::ChatRole::USER) }
    scope :ai_processing, -> {
      where(role: AiConstants::ChatRole::USER)
        .where("chat_messages.metadata ->> 'status' IN (?)", PROCESSING_STATUSES)
    }
    scope :ai_processing_active, ->(cutoff: AiConstants::Defaults::STALE_PROCESSING_TIMEOUT.ago) {
      ai_processing.where("chat_messages.updated_at >= ?", cutoff)
    }
    scope :ai_processing_stale, ->(cutoff: AiConstants::Defaults::STALE_PROCESSING_TIMEOUT.ago) {
      ai_processing.where("chat_messages.updated_at < ?", cutoff)
    }

    def user?
      role == AiConstants::ChatRole::USER
    end

    def assistant?
      role == AiConstants::ChatRole::ASSISTANT
    end

    def ai_processing?
      user? && metadata.status.in?(PROCESSING_STATUSES)
    end

    def ai_cancelled?
      metadata.status == STATUSES[:cancelled]
    end

    def chunked?
      metadata.split_id.present?
    end

    def tts_asset
      assets.find_or_initialize_by(
        type: AssetConstants::AssetType::TTS,
        source: AssetConstants::AssetSource::UPLOAD
      )
    end
  end
end
