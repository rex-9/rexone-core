# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module NotificationService
  # Sends operational alerts to Discord using the configured webhook URL.
  class Discord
    LOG_PREFIX = "[DISCORD]".freeze
    DEFAULT_COLOR = 0xEF4444
    OPEN_TIMEOUT_SECONDS = 5
    READ_TIMEOUT_SECONDS = 10

    class << self
      def post_embed(title:, description:, url: nil, fields: [], color: DEFAULT_COLOR)
        webhook_url = AppConfig::DISCORD_WEBHOOK_URL
        return true if webhook_url.blank?

        embed = {
          title: title.to_s.truncate(256),
          description: description.to_s.truncate(4096),
          color: color,
          timestamp: Time.current.iso8601,
          footer: {
            text: "#{AppConfig::APP_NAME || AppConfig::APP_SLUG} (#{Rails.env})"
          }
        }
        embed[:url] = url if url.present?
        if fields.present?
          embed[:fields] = Array(fields).map do |field|
            item = field.symbolize_keys
            {
              name: item[:name].to_s.truncate(256),
              value: item[:value].to_s.truncate(1024),
              inline: item.fetch(:inline, false)
            }
          end
        end

        uri = URI.parse(webhook_url)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = OPEN_TIMEOUT_SECONDS
        http.read_timeout = READ_TIMEOUT_SECONDS

        request = Net::HTTP::Post.new(uri.request_uri, "Content-Type" => "application/json")
        request.body = { embeds: [ embed ] }.to_json

        response = http.request(request)
        return true if response.is_a?(Net::HTTPSuccess)

        Rails.logger.warn("#{LOG_PREFIX} Webhook failed (#{response.code}): #{response.body.to_s.truncate(200)}")
        false
      rescue StandardError => error
        Rails.logger.warn("#{LOG_PREFIX} Webhook error (#{error.class}): #{error.message}")
        false
      end
    end
  end
end
