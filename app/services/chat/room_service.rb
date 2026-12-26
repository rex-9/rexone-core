# frozen_string_literal: true

# app/services/chat/room_service.rb
module Chat
  class RoomService
    Error = Class.new(StandardError)
    RoomBusyError = Class.new(Error)

    class << self
      def list(user, search: nil)
        scope = user.rooms.kept
        if search.present?
          pattern = "%#{::ActiveRecord::Base.sanitize_sql_like(search.to_s.strip)}%"
          scope = scope.where("chat_rooms.title ILIKE ?", pattern)
        end
        scope.recent
      end

      def preload_summary_stats(rooms)
        records = Array(rooms)
        return records if records.empty?

        room_ids = records.map(&:id)
        counts = ::Chat::Message.kept.where(room_id: room_ids).group(:room_id).count

        latest_rows = ::Chat::Message.kept
                                     .where(room_id: room_ids)
                                     .select("DISTINCT ON (chat_messages.room_id) chat_messages.room_id, chat_messages.content")
                                     .order("chat_messages.room_id, chat_messages.created_at DESC")
        last_by_room = latest_rows.each_with_object({}) { |row, acc| acc[row.room_id] = row.content }

        active_ids = ::Chat::Message.kept
                                    .where(room_id: room_ids)
                                    .ai_processing_active
                                    .distinct
                                    .pluck(:room_id)
                                    .to_set

        records.each do |room|
          room.define_singleton_method(:preloaded_message_count) { counts[room.id] || 0 }
          room.define_singleton_method(:preloaded_last_message_content) { last_by_room[room.id] }
          room.define_singleton_method(:preloaded_processing) { active_ids.include?(room.id) }
        end

        records
      end

      def admin_list(params = {})
        scope = if params[:discarded].to_s == "true"
                  ::Chat::Room.with_discarded.discarded.includes(:user, :messages)
        else
                  ::Chat::Room.kept.includes(:user, :messages)
        end

        scope = scope.where(user_id: params[:user_id]) if params[:user_id].present?
        scope.order(SortConstants::Columns::CHAT_ROOM.first => SortConstants::Order::DESC)
      end

      def find(user, id)
        user.rooms.kept.find(id)
      end

      def admin_find(id, with_discarded: false)
        scope = with_discarded ? ::Chat::Room.with_discarded : ::Chat::Room.kept
        scope.find(id)
      end

      def create!(user, title: nil)
        default_title = ::MessageService::Ai.t(::MessageService::Ai::DEFAULT_ROOM_TITLE)
        user.rooms.create!(
          title: title.presence || default_title
        )
      end

      def update!(room, title:)
        room.update!(title: title)
        room
      end

      def discard!(room)
        raise RoomBusyError, ::MessageService::Ai.t(::MessageService::Ai::ROOM_BUSY) if busy?(room)

        room.discard!
        room
      end

      def undiscard!(room)
        room.undiscard!
        room
      end

      def destroy!(room)
        raise RoomBusyError, ::MessageService::Ai.t(::MessageService::Ai::ROOM_BUSY) if busy?(room)

        room.destroy!
      end

      def busy?(room)
        room.processing?
      end
    end
  end
end
