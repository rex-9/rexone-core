# app/services/notification_service/center.rb

module NotificationService
  class Center
    LOG_PREFIX = "[NotificationService]".freeze
    CHANNELS = %w[socket push email].freeze
    AUDIENCES = %w[users roles all].freeze
    SUMMARY_PREVIEW_MAX_LENGTH = 160
    CONTEXT_TITLE_MAX_LENGTH = 60

    class << self
      # ===== UNIFIED METHODS =====

      def with_user_locale(user = nil, locale: nil, &block)
        target = LocaleService.extract(locale) ||
                 LocaleService.extract(user&.respond_to?(:locale) ? user.locale : nil) ||
                 LocaleService.normalize(I18n.locale)
        I18n.with_locale(target, &block)
      end

      def ai_chat_reply_ready(user_message, assistant_response)
        return if user_message.nil? || assistant_response.nil?

        assistant_messages = Array.wrap(assistant_response)
        first_message = assistant_messages.first
        return if first_message.nil?

        combined_text = assistant_messages.map(&:content).join("\n\n")
        reply_preview = preview_text(combined_text, max_length: SUMMARY_PREVIEW_MAX_LENGTH)

        deliver_ai_chat_notification(
          user_message: user_message,
          title_key: MessageService::Notification::AI_CHAT_REPLY_TITLE,
          context_title_key: MessageService::Notification::AI_CHAT_REPLY_IN_CONTEXT_TITLE,
          body_text: reply_preview,
          fallback_body_key: MessageService::Notification::AI_CHAT_REPLY_FALLBACK_BODY,
          notification_type: NotificationConstants::NotificationType::AI_RESPONSE_READY,
          operation_status: NotificationConstants::OperationStatus::COMPLETED,
          extra_data: {
            message_id: first_message.id,
            message_ids: assistant_messages.map(&:id)
          }
        )
      rescue StandardError => error
        Rails.logger.warn("#{LOG_PREFIX} ai_chat_reply_ready failed for message #{user_message&.id}: #{error.message}")
        ErrorReporterService.report(error, context: { message_id: user_message&.id })
      end

      def ai_chat_reply_failed(user_message, error)
        return if user_message.nil?

        deliver_ai_chat_notification(
          user_message: user_message,
          title_key: MessageService::Notification::AI_CHAT_FAILED_TITLE,
          context_title_key: MessageService::Notification::AI_CHAT_FAILED_IN_CONTEXT_TITLE,
          body_text: nil,
          fallback_body_key: MessageService::Notification::AI_CHAT_FAILED_BODY,
          notification_type: NotificationConstants::NotificationType::AI_RESPONSE_FAILED,
          operation_status: NotificationConstants::OperationStatus::FAILED,
          extra_data: {
            message_id: user_message.id,
            error: error&.message.to_s.truncate(240)
          }
        )
      rescue StandardError => failure_error
        Rails.logger.warn("#{LOG_PREFIX} ai_chat_reply_failed failed for message #{user_message&.id}: #{failure_error.message}")
        ErrorReporterService.report(failure_error, context: { message_id: user_message&.id })
      end

      def operation(user_id:, operation_id:, operation_type:, operation_status:, message:, link:, data: {}, clients: nil)
        notify(
          user_id: user_id,
          title: message,
          message: message,
          operation_id: operation_id,
          operation_type: operation_type,
          operation_status: operation_status,
          link: link,
          clients: clients,
          data: data,
          send_socket: true
        )
      end

      def notify(user_id:, user_email: nil, title: nil, message: nil, push_title: nil, push_body: nil, link: nil, clients: nil, data: {}, operation_id: nil, operation_type: nil, operation_status: nil, send_socket: false, send_push: false, send_email: false, email_template: nil, email_template_data: {}, template_id: nil, push_template_id: nil, **kwargs)
        results = {}
        data = data.symbolize_keys
        if template_id.present?
          template_record = Notification.find_by(id: template_id)
          clients ||= template_record&.clients
          if template_record
            template_metadata = template_record.metadata.to_h.symbolize_keys
            data = template_metadata.merge(data)
            if template_record.cta_text.present? && data[:cta_text].blank?
              data[:cta_text] = template_record.cta_text
            end
          end
        end
        clients = notification_clients(clients, link)
        push_requested = send_push && clients.include?(NotificationConstants::Client::MOBILE) && (push_title.present? || title.present? || push_template_id.present?)
        # Every push has one canonical persisted in-app notification. This gives
        # every client the same UserNotification ID for open analytics.
        send_socket ||= push_requested

        # 1. Socket (WebSocket + In-App Database Persistence)
        if send_socket
          user_notification = nil
          if User.exists?(id: user_id)
            user_notification = if operation_id.present?
              NotificationService::OperationTracker.transition(
                operation: {
                  user_id: user_id,
                  operation_id: operation_id,
                  operation_type: operation_type,
                  title: title.presence || message.presence || "Notification",
                  message: message.presence || title.presence || "Notification",
                  link: link,
                  clients: clients,
                  data: data
                },
                status: operation_status,
                broadcast: false
              )
            else
              UserNotification.new(user_id: user_id)
            end
            if user_notification && operation_id.blank?
              user_notification.assign_attributes(
                user_id: user_id,
                notification_id: template_id,
                title: title.presence || message.presence || "Notification",
                message: message.presence || title.presence || "Notification",
                link: link,
                clients: clients,
                metadata: data,
                read_at: nil
              )
              user_notification.save!
            end
          end

          results[:socket] = enqueue(:socket) do
            if user_notification
              {
                user_id: user_id,
                id: user_notification.id,
                notification_id: user_notification.notification_id,
                title: user_notification.title,
                message: user_notification.message,
                link: user_notification.link,
                clients: user_notification.clients,
                operation_id: user_notification.operation_id,
                operation_type: user_notification.operation_type,
                operation_status: user_notification.operation_status,
                data: user_notification.metadata.to_h,
                read_at: user_notification.read_at,
                created_at: user_notification.created_at.iso8601
              }.compact
            else
              {
                user_id: user_id,
                message: message || title,
                clients: clients,
                data: data
              }
            end
          end
        end

        # 2. Push notification
        if push_requested
          push_data = data.merge(
            operation_id: operation_id,
            operation_type: operation_type,
            operation_status: operation_status,
            link: link,
            AnalyticsConstants::Parameter::NOTIFICATION_ID => user_notification&.id
          ).compact
          results[:push] = enqueue(:push) do
            {
              user_id: user_id,
              title: push_title.presence || title,
              body: push_body.presence || message || title,
              data: push_data,
              template_id: push_template_id
            }.compact
          end
        end

        # 3. Email
        if send_email
          results[:email] = enqueue(:email) do
            user_email ||= User.find_by(id: user_id)&.email
            email_link = AppConfig.client_url(link) if link.present?

            if email_template.present?
              {
                to: user_email,
                template_id: email_template,
                template_data: data.merge(email_template_data.symbolize_keys).merge({ link: email_link, cta_url: email_link }.compact)
              }
            else
              resolved_subject = email_template_data[:subject].presence ||
                                 email_template_data[:title].presence ||
                                 title ||
                                 notification_message(MessageService::Notification::DEFAULT_TITLE)
              resolved_body = email_template_data[:body].presence ||
                              email_template_data[:message].presence ||
                              message ||
                              notification_message(MessageService::Notification::DEFAULT_BODY)
              {
                to: user_email,
                subject: resolved_subject,
                body: resolved_body,
                data: data.merge(email_template_data).merge({ link: email_link, cta_url: email_link }.compact)
              }
            end
          end
        end

        results
      end

      # ===== PAYMENT NOTIFICATIONS =====

      def payment_success(user, product, purchase, **kwargs)
        template = template_for(NotificationConstants::NotificationType::PAYMENT_SUCCESS)
        context = {
          product_name: product.name,
          amount: product.display_price,
          date: purchase.paid_at.strftime("%B %d, %Y")
        }

        title = template ? template.render_text(template.in_app_title, user: user, context: context) : payment_message(MessageService::Payment::PAYMENT_SUCCESS_TITLE)
        message = template ? template.render_text(template.in_app_body, user: user, context: context) : payment_message(MessageService::Payment::PAYMENT_SUCCESS_BODY, product_name: product.name, amount: product.display_price)
        push_title = template ? template.render_text(template.push_title.presence || template.in_app_title, user: user, context: context) : title
        push_body = template ? template.render_text(template.push_body.presence || template.in_app_body, user: user, context: context) : message
        link = template_link(template, NotificationConstants::Link::PAYMENT)

        notify(
          user_id: user.id,
          user_email: user.email,
          template_id: template&.id,
          title: title,
          message: message,
          push_title: push_title,
          push_body: push_body,
          link: link,
          data: { type: NotificationConstants::NotificationType::PAYMENT_SUCCESS, product_name: product.name, amount: product.display_price },
          send_socket: true,
          send_push: true,
          send_email: true,
          push_template_id: template&.push_template_id,
          email_template: template&.email_template_id.presence || "payment_purchase_confirmation",
          email_template_data: {
            user_name: user.name || user.username,
            product_name: product.name,
            amount: product.display_price,
            date: purchase.paid_at.strftime("%B %d, %Y")
          },
          **kwargs
        )
      end

      def subscription_created(user, product, subscription, **kwargs)
        template = template_for(NotificationConstants::NotificationType::SUBSCRIPTION_CREATED)
        context = {
          product_name: product.name,
          period: product.period_label,
          active_until: format_date(subscription.current_period_end)
        }

        title = template ? template.render_text(template.in_app_title, user: user, context: context) : payment_message(MessageService::Payment::SUBSCRIPTION_CREATED_TITLE, product_name: product.name)
        message = template ? template.render_text(template.in_app_body, user: user, context: context) : payment_message(MessageService::Payment::SUBSCRIPTION_CREATED_BODY)
        push_title = template ? template.render_text(template.push_title.presence || template.in_app_title, user: user, context: context) : title
        push_body = template ? template.render_text(template.push_body.presence || template.in_app_body, user: user, context: context) : message
        link = template_link(template, NotificationConstants::Link::PAYMENT)

        notify(
          user_id: user.id,
          user_email: user.email,
          template_id: template&.id,
          title: title,
          message: message,
          push_title: push_title,
          push_body: push_body,
          link: link,
          data: { type: NotificationConstants::NotificationType::SUBSCRIPTION_CREATED, product_name: product.name, active_until: subscription.current_period_end },
          send_socket: true,
          send_push: true,
          send_email: true,
          push_template_id: template&.push_template_id,
          email_template: template&.email_template_id.presence || "payment_subscription_confirmation",
          email_template_data: {
            user_name: user.name || user.username,
            product_name: product.name,
            current_period_start: format_date(subscription.current_period_start),
            current_period_end: format_date(subscription.current_period_end),
            period: product.period_label
          },
          **kwargs
        )
      end

      def subscription_canceled(user, product, subscription, **kwargs)
        active_until = subscription.current_period_end
        template = template_for(NotificationConstants::NotificationType::SUBSCRIPTION_CANCELED)
        context = {
          product_name: product.name,
          active_until: active_until ? TimeService.parse_utc(active_until)&.strftime("%B %d, %Y") : nil
        }

        title = template ? template.render_text(template.in_app_title, user: user, context: context) : payment_message(MessageService::Payment::SUBSCRIPTION_CANCELED_TITLE)
        message = template ? template.render_text(template.in_app_body, user: user, context: context) : subscription_canceled_message(product, active_until)
        push_title = template ? template.render_text(template.push_title.presence || template.in_app_title, user: user, context: context) : title
        push_body = template ? template.render_text(template.push_body.presence || template.in_app_body, user: user, context: context) : message
        link = template_link(template, NotificationConstants::Link::PAYMENT)

        notify(
          user_id: user.id,
          user_email: user.email,
          template_id: template&.id,
          title: title,
          message: message,
          push_title: push_title,
          push_body: push_body,
          link: link,
          data: {
            type: NotificationConstants::NotificationType::SUBSCRIPTION_CANCELED,
            product_name: product.name,
            active_until: active_until ? TimeService.iso8601(active_until) : nil
          },
          send_socket: true,
          send_push: true,
          send_email: true,
          push_template_id: template&.push_template_id,
          email_template: template&.email_template_id.presence || "payment_subscription_canceled",
          email_template_data: {
            user_name: user.name || user.username,
            product_name: product.name,
            canceled_on: subscription.canceled_at ? format_date(subscription.canceled_at) : payment_message(MessageService::Payment::TODAY),
            valid_until: active_until ? TimeService.parse_utc(active_until)&.strftime("%B %d, %Y") : payment_message(MessageService::Payment::END_OF_PERIOD)
          },
          **kwargs
        )
      end

      def subscription_resumed(user, product, subscription, **kwargs)
        template = template_for(NotificationConstants::NotificationType::SUBSCRIPTION_RESUMED)
        context = { product_name: product.name }

        title = template ? template.render_text(template.in_app_title, user: user, context: context) : payment_message(MessageService::Payment::SUBSCRIPTION_RESUMED_TITLE)
        message = template ? template.render_text(template.in_app_body, user: user, context: context) : payment_message(MessageService::Payment::SUBSCRIPTION_RESUMED_BODY, product_name: product.name)
        push_title = template ? template.render_text(template.push_title.presence || template.in_app_title, user: user, context: context) : title
        push_body = template ? template.render_text(template.push_body.presence || template.in_app_body, user: user, context: context) : message
        link = template_link(template, NotificationConstants::Link::PAYMENT)

        notify(
          user_id: user.id,
          user_email: user.email,
          template_id: template&.id,
          title: title,
          message: message,
          push_title: push_title,
          push_body: push_body,
          link: link,
          data: { type: NotificationConstants::NotificationType::SUBSCRIPTION_RESUMED, product_name: product.name },
          send_socket: true,
          send_push: true,
          send_email: true,
          push_template_id: template&.push_template_id,
          email_template: template&.email_template_id.presence || "payment_subscription_resumed",
          email_template_data: {
            user_name: user.name || user.username,
            product_name: product.name,
            current_period_end: format_date(subscription.current_period_end)
          },
          **kwargs
        )
      end

      def payment_failed(user, product, subscription = nil, **kwargs)
        product_name = product&.name.to_s
        amount = product&.display_price || subscription&.display_price || ""
        template = template_for(NotificationConstants::NotificationType::PAYMENT_FAILED)
        due_date = subscription&.current_period_end ? format_date(subscription.current_period_end) : ""
        context = {
          product_name: product_name,
          amount: amount,
          due_date: due_date
        }

        title = template ? template.render_text(template.in_app_title, user: user, context: context) : payment_message(MessageService::Payment::PAYMENT_FAILED_TITLE)
        message = template ? template.render_text(template.in_app_body, user: user, context: context) : payment_message(MessageService::Payment::PAYMENT_FAILED_BODY, product_name: product_name, amount: amount)
        push_title = template ? template.render_text(template.push_title.presence || template.in_app_title, user: user, context: context) : title
        push_body = template ? template.render_text(template.push_body.presence || template.in_app_body, user: user, context: context) : message
        link = template_link(template, NotificationConstants::Link::PAYMENT)

        notify(
          user_id: user.id,
          user_email: user.email,
          template_id: template&.id,
          title: title,
          message: message,
          push_title: push_title,
          push_body: push_body,
          link: link,
          data: { type: NotificationConstants::NotificationType::PAYMENT_FAILED, product_name: product_name, amount: amount },
          send_socket: true,
          send_push: true,
          send_email: true,
          push_template_id: template&.push_template_id,
          email_template: template&.email_template_id.presence || "payment_failed",
          email_template_data: {
            user_name: user.name || user.username,
            product_name: product_name,
            due_date: due_date
          },
          **kwargs
        )
      end

      # ===== AUTH NOTIFICATIONS =====

      def welcome(user, **kwargs)
        user = user.is_a?(User) ? user : User.find_by(id: user)
        user_name = user&.name.presence || user&.username.presence || "User"
        template = template_for(NotificationConstants::NotificationType::WELCOME)
        context = { user_name: user_name }

        title = template ? template.render_text(template.in_app_title, user: user, context: context) : notification_message(MessageService::Notification::WELCOME_TITLE)
        message = template ? template.render_text(template.in_app_body, user: user, context: context) : notification_message(MessageService::Notification::WELCOME_BODY, name: user_name)
        push_title = template ? template.render_text(template.push_title.presence || template.in_app_title, user: user, context: context) : title
        push_body = template ? template.render_text(template.push_body.presence || template.in_app_body, user: user, context: context) : message
        link = template_link(template, NotificationConstants::Link::HOME)

        notify(
          user_id: user&.id,
          user_email: user&.email,
          template_id: template&.id,
          title: title,
          message: message,
          push_title: push_title,
          push_body: push_body,
          link: link,
          data: { type: NotificationConstants::NotificationType::WELCOME, user_name: user_name },
          send_push: true,
          send_socket: true,
          send_email: false,
          push_template_id: template&.push_template_id,
          email_template: template&.email_template_id.presence || "welcome",
          email_template_data: {
            user_name: user_name
          },
          **kwargs
        )
      end

      def sign_in_alert(user, **kwargs)
        user = user.is_a?(User) ? user : User.find_by(id: user)
        user_name = user&.name.presence || user&.username.presence || "User"
        time_str = Time.current.strftime("%B %d, %Y %H:%M UTC")
        template = template_for(NotificationConstants::NotificationType::SIGN_IN_ALERT)
        context = { user_name: user_name, time: time_str }

        title = template ? template.render_text(template.in_app_title, user: user, context: context) : notification_message(MessageService::Notification::SIGN_IN_ALERT_TITLE)
        message = template ? template.render_text(template.in_app_body, user: user, context: context) : notification_message(MessageService::Notification::SIGN_IN_ALERT_BODY, name: user_name)
        push_title = template ? template.render_text(template.push_title.presence || template.in_app_title, user: user, context: context) : title
        push_body = template ? template.render_text(template.push_body.presence || template.in_app_body, user: user, context: context) : message
        link = template&.link.presence

        notify(
          user_id: user&.id,
          user_email: user&.email,
          template_id: template&.id,
          title: title,
          message: message,
          push_title: push_title,
          push_body: push_body,
          link: link,
          data: { type: NotificationConstants::NotificationType::SIGN_IN_ALERT, time: Time.current.iso8601, user_name: user_name },
          send_push: true,
          send_socket: true,
          send_email: false,
          push_template_id: template&.push_template_id,
          email_template: template&.email_template_id.presence || "sign_in_alert",
          email_template_data: {
            user_name: user_name,
            time: time_str
          },
          **kwargs
        )
      end

      def iam_updated(user)
        title = notification_message(MessageService::Notification::IAM_UPDATED_TITLE)
        body = notification_message(MessageService::Notification::IAM_UPDATED_BODY)
        notify(
          user_id: user.id,
          title: title,
          message: body,
          push_title: title,
          push_body: body,
          clients: NotificationConstants::Client::DEFAULT,
          data: { type: NotificationConstants::NotificationType::IAM_UPDATED },
          send_socket: true,
          send_push: true
        )
      end

      def ai_model_deprecated(user, profile:, provider:, deprecated_model:, replacement_model:, raw_error: nil)
        title = notification_message(MessageService::Notification::AI_MODEL_DEPRECATED_TITLE)
        body = if replacement_model.present?
          notification_message(
            MessageService::Notification::AI_MODEL_DEPRECATED_MIGRATED_BODY,
            provider: provider.to_s.upcase,
            deprecated_model: deprecated_model,
            profile: profile.key,
            replacement_model: replacement_model
          )
        else
          notification_message(
            MessageService::Notification::AI_MODEL_DEPRECATED_NO_FALLBACK_BODY,
            provider: provider.to_s.upcase,
            deprecated_model: deprecated_model,
            profile: profile.key
          )
        end

        notify(
          user_id: user.id,
          user_email: user.email,
          title: title,
          message: body,
          push_title: title,
          push_body: body,
          link: NotificationConstants::Link::ADMIN_AI_PROFILES,
          clients: NotificationConstants::Client::DEFAULT,
          data: {
            type: NotificationConstants::NotificationType::AI_MODEL_DEPRECATED,
            provider: provider,
            deprecated_model: deprecated_model,
            replacement_model: replacement_model,
            profile_key: profile.key,
            raw_error: raw_error&.to_s&.truncate(240)
          }.compact,
          send_socket: true,
          send_push: true,
          send_email: true
        )
      end

      def client_error_alert(client_log)
        return if client_log.blank? || AppConfig::DISCORD_WEBHOOK_URL.blank?

        severity = client_log.severity.to_s
        return unless [ LogConstants::Severity::ERROR, LogConstants::Severity::CRITICAL ].include?(severity)

        app_version = client_log.metadata&.app_version.presence || client_log.version&.number.presence || "N/A"

        platform = client_log.platform.to_s.presence || "unknown"
        environment = client_log.environment.to_s.presence || Rails.env
        route = [ client_log.method.presence, client_log.url.presence ].compact.join(" ").presence || "N/A"
        os_info = [ client_log.os.presence, client_log.os_version.presence ].compact.join(" ").presence || "N/A"
        device_info = client_log.device.presence || client_log.browser.presence || "N/A"
        reporter = client_log.user&.email.presence || "Anonymous"
        trace_lines = Array(client_log.stack_trace).first(8).join("\n").strip
        description = +"**Message:** #{client_log.message.to_s.truncate(400)}"
        description << "\n```text\n#{trace_lines.truncate(900)}\n```" if trace_lines.present?

        color = severity == LogConstants::Severity::CRITICAL ? 0xDC2626 : 0xEF4444
        admin_path = "/admin/logs/#{client_log.id}"

        enqueue(:discord) do
          {
            title: "[Client #{severity.upcase}] #{platform} (#{environment}) - #{client_log.message.to_s.truncate(100)}",
            description: description,
            url: "#{AppConfig::CLIENT_BASE_URL}#{admin_path}",
            color: color,
            fields: [
              { name: "Platform", value: platform, inline: true },
              { name: "Environment", value: environment, inline: true },
              { name: "App Version", value: app_version.to_s, inline: true },
              { name: "OS", value: os_info, inline: true },
              { name: "Device / Browser", value: device_info, inline: true },
              { name: "User", value: reporter, inline: true },
              { name: "Trigger / Route", value: route, inline: false }
            ]
          }
        end
      rescue StandardError => error
        Rails.logger.warn("#{LOG_PREFIX} client_error_alert failed: #{error.message}")
      end

      # ===== EMAIL ONLY =====

      def confirmation_email(email:, code:, **kwargs)
        enqueue(:email) do
          {
            to: email,
            template_id: "email_confirmation",
            template_data: {
              code: code,
              email: email
            }
          }
        end
      end

      def password_reset_email(email:, token:, **kwargs)
        enqueue(:email) do
          {
            to: email,
            template_id: "password_reset",
            template_data: {
              token: token,
              email: email,
              reset_url: "#{AppConfig::CLIENT_BASE_URL}#{AuthConstants::ClientRoutes::PASSWORD_RESET}?reset_password_token=#{token}"
            }
          }
        end
      end

      def email(email:, subject:, body:, **kwargs)
        enqueue(:email) do
          { to: email, subject: subject, body: body }
        end
      end

      private

      def notification_clients(clients, link)
        explicit = Array(clients).map(&:to_s).reject(&:blank?).uniq
        return explicit if explicit.any?
        return NotificationConstants::Client::ADMIN_PORTAL if link.to_s.start_with?(NotificationConstants::Link::ADMIN_PREFIX)

        NotificationConstants::Client::DEFAULT
      end

      def deliver_ai_chat_notification(user_message:, title_key:, context_title_key:, body_text:, fallback_body_key:, notification_type:, operation_status:, extra_data:)
        room = user_message.room
        return if room.nil?

        context_label = chat_context_label(room)
        resolved_locale = user_message.metadata&.locale.presence

        title, body = with_user_locale(room.user, locale: resolved_locale) do
          resolved_title = if context_label.present?
            notification_message(context_title_key, context: context_label)
          else
            notification_message(title_key)
          end
          resolved_body = body_text.presence || notification_message(fallback_body_key)
          [ resolved_title, resolved_body ]
        end

        notify(
          user_id: room.user_id,
          title: title,
          message: body,
          push_title: title,
          push_body: body,
          link: NotificationConstants::Link.chat_room(room.id),
          clients: NotificationConstants::Client::DEFAULT,
          operation_id: NotificationConstants::OperationType.for(NotificationConstants::OperationType::AI_RESPONSE, user_message.id),
          operation_type: NotificationConstants::OperationType::AI_RESPONSE,
          operation_status: operation_status,
          data: {
            type: notification_type,
            target_type: NotificationConstants::TargetType::CHAT_ROOM,
            room_id: room.id
          }.merge(extra_data).compact,
          send_push: true,
          send_socket: true,
          send_email: false
        )
      end

      def chat_context_label(room)
        room_title = room.title.to_s.strip
        if room_title.present? && !room.default_title?
          return truncate_plain(room_title, max_length: CONTEXT_TITLE_MAX_LENGTH)
        end

        nil
      end

      def preview_text(raw, max_length: SUMMARY_PREVIEW_MAX_LENGTH)
        cleaned = strip_markdown(raw)
        return nil if cleaned.blank?

        truncate_plain(cleaned, max_length: max_length)
      end

      def strip_markdown(raw)
        text = raw.to_s.dup
        text.gsub!(/```[^\n]*\n.*?```/m, " ")
        text.gsub!(/`([^`]+)`/, '\1')
        text.gsub!(/!\[([^\]]*)\]\([^)]+\)/, '\1')
        text.gsub!(/\[([^\]]+)\]\([^)]+\)/, '\1')
        text.gsub!(/^\s*\#{1,6}\s+/, "")
        text.gsub!(/^\s*(?:[-*•]|\d+[.)])\s+/, "")
        text.gsub!(/\*\*|__|~~|\*/, "")
        text.gsub!(/\s+/, " ")
        text.strip
      end

      def truncate_plain(raw, max_length:)
        clean = raw.to_s.gsub(/\s+/, " ").strip
        return "" if clean.blank?
        return clean if clean.length <= max_length

        clean.truncate(max_length, separator: /\s+/, omission: "...")
      end

      def template_for(event)
        return nil unless defined?(Notification)

        Notification.find_by(event: event)
      rescue ActiveRecord::StatementInvalid
        nil
      end

      def template_link(template, fallback)
        return fallback unless template&.link.present?
        return template.link if template.link.in?(NotificationConstants::Link::TEMPLATE_LINKS)
        return template.link if template.link.start_with?(NotificationConstants::Link::HTTPS_PREFIX)

        fallback
      end

      def format_date(time)
        time&.strftime("%B %d, %Y")
      end

      def notification_message(key, **options)
        MessageService::Notification.t(key, **options)
      end

      def payment_message(key, **options)
        MessageService::Payment.t(key, **options)
      end

      def subscription_canceled_message(product, active_until)
        key = if active_until.present?
          MessageService::Payment::SUBSCRIPTION_CANCELED_BODY_WITH_DATE
        else
          MessageService::Payment::SUBSCRIPTION_CANCELED_BODY
        end

        payment_message(
          key,
          product_name: product.name,
          active_until: active_until ? TimeService.parse_utc(active_until)&.strftime("%B %d, %Y") : nil
        )
      end

      def enqueue(channel)
        Notification::DeliverJob.perform_later(
          channel: channel,
          payload: yield
        )

        true
      rescue StandardError => error
        ErrorReporterService.report(error)
        Rails.logger.error(
          "#{LOG_PREFIX} Could not enqueue #{channel} delivery: " \
          "#{error.class}: #{error.message}"
        )

        false
      end
    end
  end
end
