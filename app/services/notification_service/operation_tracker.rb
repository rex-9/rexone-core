module NotificationService
  class OperationTracker
    LOG_PREFIX = "[NotificationOperation]".freeze

    class << self
      def transition(operation:, status:, error: nil, broadcast: true)
        attributes = operation.symbolize_keys
        retried = false
        notification = begin
          record = UserNotification.find_or_initialize_by(
            user_id: attributes.fetch(:user_id),
            operation_id: attributes.fetch(:operation_id)
          )
          clients = if attributes[:link].to_s.start_with?(NotificationConstants::Link::ADMIN_PREFIX)
            NotificationConstants::Client::ADMIN_PORTAL
          else
            attributes[:clients] || record.clients.presence || NotificationConstants::Client::DEFAULT
          end
          metadata = (attributes[:data] || {}).compact
          record.assign_attributes(
            title: attributes.fetch(:title),
            message: error.presence || attributes.fetch(:message),
            link: attributes[:link],
            clients: clients,
            operation_type: attributes.fetch(:operation_type),
            operation_status: status,
            metadata: metadata,
            read_at: nil
          )
          record.save!
          record
        rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => exception
          raise if retried
          raise if exception.is_a?(ActiveRecord::RecordInvalid) &&
            !exception.record.errors.added?(:operation_id, :taken)

          retried = true
          retry
        end

        if broadcast
          SocketService::Client.broadcast(
            user_id: notification.user_id,
            id: notification.id,
            notification_id: notification.notification_id,
            title: notification.title,
            message: notification.message,
            link: notification.link,
            clients: notification.clients,
            operation_id: notification.operation_id,
            operation_type: notification.operation_type,
            operation_status: notification.operation_status,
            data: notification.metadata.to_h,
            read_at: notification.read_at,
            created_at: notification.created_at.iso8601
          )
        end

        notification
      rescue StandardError => exception
        ErrorReporterService.report(exception)
        Rails.logger.error("#{LOG_PREFIX} transition failed: #{exception.class}: #{exception.message}")
        nil
      end
    end
  end
end
