# frozen_string_literal: true

# app/services/chat/message_service.rb
module Chat
  class MessageService
    Error = Class.new(StandardError)

    class Result
      attr_reader :message, :job, :operation_id, :link, :messages

      def initialize(message:, job: nil, operation_id: nil, link: nil, messages: nil)
        @message = message
        @job = job
        @operation_id = operation_id
        @link = link
        @messages = messages || [ message ].compact
      end
    end

    class CancelResult
      attr_reader :room, :cancelled_messages

      def initialize(room:, cancelled_messages:)
        @room = room
        @cancelled_messages = cancelled_messages
      end
    end

    LOG_PREFIX = "[Chat]".freeze

    class << self
      def list(room, params = {})
        room.messages.chronological.includes(assets: %i[thumbnail subtitles])
      end

      def admin_list(params = {})
        scope = if params[:discarded].to_s == "true"
                  ::Chat::Message.with_discarded.discarded.includes(:room)
        else
                  ::Chat::Message.kept.includes(:room)
        end

        scope = scope.where(room_id: params[:room_id]) if params[:room_id].present?
        scope = scope.where(role: params[:role]) if params[:role].present?
        scope = scope.joins(:room).where(chat_rooms: { user_id: params[:user_id] }) if params[:user_id].present?
        scope.order(SortConstants::Columns::CHAT_MSG.first => SortConstants::Order::DESC)
      end

      def find(id, with_discarded: false)
        scope = with_discarded ? ::Chat::Message.with_discarded : ::Chat::Message.kept
        scope.find(id)
      end

      def update!(message, attributes)
        message.update!(attributes)
        message
      end

      def discard!(message)
        message.discard!
        message
      end

      def undiscard!(message)
        message.undiscard!
        message
      end

      def destroy!(message)
        message.destroy!
      end

      def clear_history!(room)
        raise Error, ::MessageService::Ai.t(::MessageService::Ai::ROOM_BUSY) if room.processing?

        room.messages.destroy_all
      end

      def send_user_message!(user:, room:, content:, asset_ids: nil)
        chunks = Chat::TextService.chunk(content)
        split_id = chunks.size > 1 ? SecureRandom.uuid : nil
        messages = []

        room.with_lock do
          chunks.each_with_index do |chunk_text, index|
            metadata = {}
            if split_id
              metadata[:split_id] = split_id
              metadata[:chunk_index] = index
              metadata[:total_chunks] = chunks.size
            end

            msg = room.messages.create!(
              role: AiConstants::ChatRole::USER,
              content: chunk_text,
              metadata: metadata
            )
            messages << msg
          end

          if asset_ids.present?
            Chat::AttachmentContext.attach_assets!(
              user: user,
              message: messages.last,
              asset_ids: asset_ids
            )
          end

          room.update_title_from_first_message!(content) if room.default_title?
        end

        messages.size > 1 ? messages : messages.first
      end

      def queue_ai_response!(user:, room:, content:, profile_key: nil, asset_ids: nil, context: nil, locale: nil)
        resolved = Ai::ProfileService.resolve_slash_command(content)
        effective_profile_key = profile_key.presence || resolved[:profile_key]
        effective_content = resolved[:slash_command].present? ? resolved[:content] : content.to_s
        slash_command = resolved[:slash_command]
        resolved_locale = LocaleService.normalize(locale)
        profile = Ai::ProfileService.resolve!(effective_profile_key)

        chunks = Chat::TextService.chunk(effective_content)
        split_id = chunks.size > 1 ? SecureRandom.uuid : nil
        messages = []
        message = nil
        job = nil
        operation_id = nil
        link = nil

        room.with_lock do
          expire_stale_processing!(room)
          raise Error, ::MessageService::Ai.t(::MessageService::Ai::ALREADY_PROCESSING) if room.processing?

          chunks.each_with_index do |chunk_text, index|
            is_last = (index == chunks.size - 1)
            metadata = {}
            if split_id
              metadata[:split_id] = split_id
              metadata[:chunk_index] = index
              metadata[:total_chunks] = chunks.size
            end

            if is_last
              metadata[:status] = Chat::Message::STATUSES[:queued]
              metadata[:system_prompt] = profile.system_prompt
              metadata[:temperature] = profile.temperature.to_f
              metadata[:max_tokens] = profile.max_output_tokens
              metadata[:locale] = resolved_locale
              metadata[:slash_command] = slash_command if slash_command.present?
              metadata[:context] = context if context.present?

              message = room.messages.create!(
                role: AiConstants::ChatRole::USER,
                content: chunk_text,
                metadata: metadata,
                ai_profile: profile
              )
            else
              message = room.messages.create!(
                role: AiConstants::ChatRole::USER,
                content: chunk_text,
                metadata: metadata
              )
            end
            messages << message
          end

          if asset_ids.present?
            Chat::AttachmentContext.attach_assets!(
              user: user,
              message: message,
              asset_ids: asset_ids
            )
          end

          room.update_title_from_first_message!(effective_content) if room.default_title?

          job = Chat::ProcessMessageJob.perform_later(message.id)
          operation_id = operation_id_for(message)
          link = NotificationConstants::Link.chat_room(room.id)
        end

        broadcast_room_status(room, status: Chat::Message::STATUSES[:queued], message_id: message.id)
        Result.new(message: message, job: job, operation_id: operation_id, link: link, messages: messages)
      end

      def cancel_ai_response!(room:)
        cancelled_messages = []
        room.with_lock do
          active = room.messages.kept.ai_processing.to_a
          timestamp = Time.current.iso8601
          active.each do |msg|
            msg.metadata.status = Chat::Message::STATUSES[:cancelled]
            msg.metadata.cancelled_at = timestamp
            msg.save!
            cancelled_messages << msg
          end
        end

        if cancelled_messages.any?
          broadcast_room_status(
            room,
            status: Chat::Message::STATUSES[:cancelled],
            message_id: cancelled_messages.last.id
          )
        end

        CancelResult.new(room: room, cancelled_messages: cancelled_messages)
      end

      def process_ai_response!(message_id)
        message = Chat::Message.find(message_id)
        return if message.discarded? || message.ai_cancelled?
        return if message.metadata.status == Chat::Message::STATUSES[:completed]

        update_status!(message, Chat::Message::STATUSES[:processing])
        broadcast_room_status(message.room, status: Chat::Message::STATUSES[:processing], message_id: message.id)

        result = Ai::RunService.execute_chat(
          user: message.room.user,
          feature: AiConstants::RunFeature::CHAT,
          profile_key: message.ai_profile&.key || AiConstants::ProfileKey::CHAT,
          messages: conversation_for(message),
          chat_message: message,
          metadata: { room_id: message.room_id }
        )

        raise Ai::Providers::Error, result[:error] if result[:error].present?

        response = Ai::Providers::Client.text_from(result)
        raise Ai::Providers::Error, ::MessageService::Ai.t(::MessageService::Ai::NO_RESPONSE) if response.blank?

        assistant_message = nil
        message.room.with_lock do
          message.reload
          if message.discarded? || message.ai_cancelled?
            Rails.logger.info("#{LOG_PREFIX} Skipping persist for cancelled/discarded message #{message.id}")
            return
          end

          assistant_message = persist_response!(message, response, result)
        end

        broadcast_room_status(message.room, status: Chat::Message::STATUSES[:completed], message_id: message.id)
        ::NotificationService::Center.ai_chat_reply_ready(message, assistant_message)
      rescue Ai::Providers::Error => error
        if message.present? && !message.reload.ai_cancelled? && !message.discarded?
          update_status!(message, Chat::Message::STATUSES[:processing], error: error.message)
        end
        raise
      rescue StandardError => error
        fail_ai_response!(message_id, error)
        raise
      end

      def fail_ai_response!(message_id, error)
        message = Chat::Message.find_by(id: message_id)
        return unless message
        return if message.discarded? || message.ai_cancelled?
        return if message.metadata.status == Chat::Message::STATUSES[:completed]

        update_status!(message, Chat::Message::STATUSES[:failed], error: error.message)
        broadcast_room_status(message.room, status: Chat::Message::STATUSES[:failed], message_id: message.id)
        ::NotificationService::Center.ai_chat_reply_failed(message, error)
      end

      def broadcast_room_status(room, status:, message_id: nil)
        return if room.nil?

        SocketService::Client.broadcast(
          user_id: room.user_id,
          title: room.title,
          message: status,
          link: NotificationConstants::Link.chat_room(room.id),
          operation_id: message_id ? NotificationConstants::OperationType.for(NotificationConstants::OperationType::AI_RESPONSE, message_id) : nil,
          operation_type: NotificationConstants::OperationType::AI_RESPONSE,
          operation_status: status,
          data: {
            type: NotificationConstants::NotificationType::CHAT_ROOM_STATUS,
            room_id: room.id,
            message_id: message_id,
            status: status,
            processing: Chat::Message::PROCESSING_STATUSES.include?(status),
            cancelled: (status == Chat::Message::STATUSES[:cancelled] ? true : nil),
            silent: true
          }.compact
        )
      rescue StandardError => error
        ErrorReporterService.report(error, context: { room_id: room&.id, status: status })
      end

      private

      def operation_id_for(message)
        NotificationConstants::OperationType.for(NotificationConstants::OperationType::AI_RESPONSE, message.id)
      end

      def link_for(room)
        "/ai?room_id=#{room.id}"
      end

      def update_status!(message, status, error: nil)
        message.metadata.status = status
        message.metadata.error = error if error.present?
        message.save!
      end

      def expire_stale_processing!(room)
        room.messages.kept.ai_processing_stale.find_each do |stale|
          stale.metadata.status = Chat::Message::STATUSES[:failed]
          stale.metadata.error = ::MessageService::Ai.t(::MessageService::Ai::RESPONSE_FAILED)
          stale.save!
        end
      end

      def conversation_for(message)
        history_limit = message.ai_profile&.history_max_messages || AiConstants::Defaults::HISTORY_MAX_MESSAGES
        history = message.room.messages.kept
                         .includes(:assets)
                         .where("created_at < :time OR (created_at = :time AND id < :id)", time: message.created_at, id: message.id)
                         .chronological
                         .last(history_limit)

        all_messages = history + [ message ]

        grouped = []
        all_messages.each do |msg|
          split_id = msg.metadata.split_id
          msg_assets = msg.assets.reject(&:discarded?)
          if split_id.present? && grouped.last && grouped.last[:split_id] == split_id && grouped.last[:role] == msg.role
            grouped.last[:content] = "#{grouped.last[:content]}\n\n#{msg.content}"
            grouped.last[:assets].concat(msg_assets)
          else
            grouped << {
              role: msg.role,
              content: msg.content,
              split_id: split_id,
              assets: msg_assets.dup,
              is_current: msg.id == message.id
            }
          end
        end

        provider = message.ai_profile&.provider || AiConstants::Provider.default_provider
        provider_supports_vision = AiConstants::Provider.supports_vision?(provider)
        user = message.room.user

        payload = grouped.map do |item|
          content = if item[:role] == AiConstants::ChatRole::USER && item[:assets].any?
            Chat::AttachmentContext.build_user_content(
              text: item[:content],
              assets: item[:assets],
              user: user,
              include_inline_images: item[:is_current],
              provider_supports_vision: provider_supports_vision
            )
          else
            item[:content]
          end
          { role: item[:role], content: content }
        end

        system_prompt = message.metadata.system_prompt.presence || message.ai_profile&.system_prompt
        payload.unshift(role: AiConstants::ChatRole::SYSTEM, content: system_prompt) if system_prompt.present?

        payload
      end

      def persist_response!(user_message, response_text, result)
        chunks = Chat::TextService.chunk(response_text)
        split_id = chunks.size > 1 ? SecureRandom.uuid : nil
        assistant_messages = []
        usage = result[AiConstants::UsageKeys::USAGE]
        model = result[AiConstants::ResponseKeys::MODEL] || user_message.ai_profile&.model

        Chat::Message.transaction do
          chunks.each_with_index do |chunk_text, index|
            metadata = {
              status: Chat::Message::STATUSES[:completed],
              usage: usage,
              model: model
            }
            if split_id
              metadata[:split_id] = split_id
              metadata[:chunk_index] = index
              metadata[:total_chunks] = chunks.size
            end

            msg = user_message.room.messages.create!(
              role: AiConstants::ChatRole::ASSISTANT,
              content: chunk_text,
              ai_profile: user_message.ai_profile,
              metadata: metadata
            )
            assistant_messages << msg
          end

          user_message.metadata.assistant_message_id = assistant_messages.first.id
          user_message.metadata.status = Chat::Message::STATUSES[:completed]
          user_message.metadata.error = nil
          user_message.save!

          room = user_message.room
          room.update_title_from_first_message! if room.default_title?
        end

        assistant_messages.size > 1 ? assistant_messages : assistant_messages.first
      end
    end
  end
end
