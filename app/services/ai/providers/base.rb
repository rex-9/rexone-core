# frozen_string_literal: true

require "net/http"
require "json"
require "uri"

module Ai
  module Providers
    class Base
      TRANSIENT_HTTP_STATUSES = [ 408, 429, 500, 502, 503, 504 ].freeze
      QUOTA_EXCEEDED_PATTERN = /quota|rate[\s_-]*limit|resource[\s_-]*exhausted|limit:\s*0|too many requests|billing|insufficient_quota/i

      def chat(messages:, model: nil, temperature: nil, max_tokens: nil, timeout_seconds: nil)
        uri = chat_uri
        http = build_http(uri, timeout_seconds)
        request = build_post_request(uri)
        request.body = {
          model: model.presence || default_model,
          messages: messages,
          temperature: temperature || AiConstants::Defaults::TEMPERATURE,
          max_tokens: max_tokens || AiConstants::Defaults::MAX_OUTPUT_TOKENS,
          stream: false
        }.to_json

        response = http.request(request)
        if response.code == "200"
          JSON.parse(response.body)
        else
          http_status = response.code.to_i
          message = extract_error_message(response.body) || "HTTP #{response.code}"
          Rails.logger.error("#{log_prefix} Error: #{response.code} - #{response.body}")
          {
            error: MessageService::Ai.t(MessageService::Ai::PROVIDER_ERROR, details: message),
            http_status: http_status,
            raw_error: message,
            deprecated_model: model_deprecated_response?(http_status, message),
            quota_exceeded: quota_exceeded_response?(http_status, message),
            transient_error: TRANSIENT_HTTP_STATUSES.include?(http_status)
          }
        end
      rescue JSON::ParserError => error
        Rails.logger.error("#{log_prefix} JSON Parse Error: #{error.message}")
        {
          error: MessageService::Ai.t(MessageService::Ai::PROVIDER_ERROR, details: error.message),
          raw_error: "#{error.class}: #{error.message}",
          transient_error: true
        }
      rescue Timeout::Error, Net::OpenTimeout, Net::ReadTimeout, Errno::EINVAL, Errno::ECONNRESET, EOFError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, Net::ProtocolError, SocketError, OpenSSL::SSL::SSLError => error
        Rails.logger.error("#{log_prefix} Network Error: #{error.message}")
        {
          error: MessageService::Ai.t(MessageService::Ai::PROVIDER_ERROR, details: error.message),
          raw_error: "#{error.class}: #{error.message}",
          transient_error: true
        }
      end

      def stream_chat(messages:, model: nil, temperature: nil, max_tokens: nil, timeout_seconds: nil, &block)
        uri = chat_uri
        http = build_http(uri, timeout_seconds)
        request = build_post_request(uri)
        request.body = {
          model: model.presence || default_model,
          messages: messages,
          temperature: temperature || AiConstants::Defaults::TEMPERATURE,
          max_tokens: max_tokens || AiConstants::Defaults::MAX_OUTPUT_TOKENS,
          stream: true
        }.to_json

        http.request(request) do |response|
          response.read_body do |chunk|
            chunk.split("\n").each do |line|
              next unless line.start_with?("data: ")

              data = line.sub("data: ", "").strip
              break if data == "[DONE]"

              begin
                parsed = JSON.parse(data)
                content = parsed.dig("choices", 0, "delta", "content")
                block.call(content) if content
              rescue JSON::ParserError
                # Ignore malformed stream chunks
              end
            end
          end
        end
      rescue StandardError => error
        Rails.logger.error("#{log_prefix} Stream Error: #{error.message}")
        block.call(nil)
      end

      protected

      def provider_name
        raise NotImplementedError
      end

      def api_key
        raise NotImplementedError
      end

      def base_url
        raise NotImplementedError
      end

      def default_model
        raise NotImplementedError
      end

      private

      def log_prefix
        "[#{provider_name}]"
      end

      def chat_uri
        URI("#{base_url.chomp('/')}/chat/completions")
      end

      def build_http(uri, timeout_seconds)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = (uri.scheme == "https")
        if timeout_seconds.present?
          http.open_timeout = timeout_seconds
          http.read_timeout = timeout_seconds
        end
        http
      end

      def build_post_request(uri)
        request = Net::HTTP::Post.new(uri.request_uri)
        request["Content-Type"] = "application/json"
        request["Authorization"] = "Bearer #{api_key}"
        request
      end

      def extract_error_message(body)
        return nil if body.blank?

        parsed = JSON.parse(body)
        entry = parsed.is_a?(Array) ? parsed.first : parsed
        return nil unless entry.is_a?(Hash)

        error = entry["error"]
        (error.is_a?(Hash) ? error["message"] : error.to_s.presence) || entry["message"]
      rescue JSON::ParserError
        nil
      end

      def model_deprecated_response?(http_status, message)
        return false unless [ 400, 404, 410 ].include?(http_status)
        return false if message.blank?

        text = message.to_s
        if [ 404, 410 ].include?(http_status)
          return text.match?(/models?\/|not found|deprecated|discontinued|retired|shut\s*down|no longer (?:available|supported)|does not exist|not supported for generatecontent/i)
        end

        text.match?(/(?:model|models\/).*(?:deprecated|discontinued|retired|shut\s*down|no longer (?:available|supported))|(?:deprecated|discontinued|retired|shut\s*down|no longer (?:available|supported)).*(?:model|models\/)/i)
      end

      def quota_exceeded_response?(http_status, message)
        return true if http_status == 429

        message.to_s.match?(QUOTA_EXCEEDED_PATTERN)
      end
    end
  end
end
