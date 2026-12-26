# app/serializers/chat/room_serializer.rb

class Chat::RoomSerializer < ApplicationSerializer
  attributes :id, :title, :metadata, :created_at, :updated_at

  attribute :user_id do |room|
    room.user_id
  end

  attribute :message_count do |room|
    if room.respond_to?(:preloaded_message_count)
      room.preloaded_message_count
    else
      room.messages.kept.count
    end
  end

  attribute :last_message do |room|
    if room.respond_to?(:preloaded_last_message_content)
      room.preloaded_last_message_content
    else
      room.last_message&.content
    end
  end

  attribute :processing do |room|
    if room.respond_to?(:preloaded_processing)
      room.preloaded_processing
    else
      room.processing?
    end
  end

  belongs_to :user, serializer: UserSerializer
  has_many :messages, serializer: Chat::MessageSerializer
end
