# app/models/chat/room.rb

module Chat
  class Room < ApplicationRecord
    self.table_name = "chat_rooms"

    belongs_to :user
    has_many :messages, class_name: "Chat::Message", dependent: :destroy

    has_metadata Chat::Room::Metadata

    validates :title, presence: true

    scope :recent, -> { order(updated_at: SortConstants::Order::DESC) }
    scope :for_user, ->(user) { where(user: user) }

    def last_message
      messages.order(SortConstants::Columns::CHAT_MSG.first => SortConstants::Order::DESC).first
    end

    def message_count
      messages.count
    end

    def active_processing_message
      messages.ai_processing_active.order(created_at: :desc).first
    end

    def processing?
      active_processing_message.present?
    end

    def default_title?
      return true if title.blank?

      LocaleService::SUPPORTED.any? do |locale|
        title == ::MessageService::Ai.t(::MessageService::Ai::DEFAULT_ROOM_TITLE, locale: locale)
      end
    end

    def update_title_from_first_message!(content = nil)
      source_text = content.to_s.strip
      if source_text.blank?
        first_message = messages.user_messages.order(:created_at).first
        source_text = first_message&.content.to_s.strip
      end
      return if source_text.blank?

      cleaned = source_text.gsub(/\s+/, " ").sub(%r{\A/[a-z0-9_-]+\s*}i, "").strip
      return if cleaned.blank?

      new_title = cleaned.truncate(50, omission: "...")
      update(title: new_title)
    end
  end
end
