# frozen_string_literal: true

require "base64"
require "tmpdir"

# app/services/chat/attachment_context.rb
# Links uploaded image, document, and audio assets to chat messages and builds
# multimodal image_url parts or cached extracted text context for LLM requests.
module Chat
  class AttachmentContext
    LOG_PREFIX = "[Chat::AttachmentContext]".freeze
    MAX_ATTACHMENTS_PER_MESSAGE = 4
    MAX_INLINE_IMAGE_BYTES = 10 * 1024 * 1024
    MAX_DOC_CHARS_PER_ATTACHMENT = 12_000

    class << self
      def attach_assets!(user:, message:, asset_ids:)
        ids = Array(asset_ids).filter_map { |id| id.to_s.strip.presence }.uniq.first(MAX_ATTACHMENTS_PER_MESSAGE)
        return [] if ids.empty?

        candidates = Asset.kept.where(id: ids)
        attached = []

        candidates.each do |asset|
          next unless asset.owned_by?(user)
          next if asset.format.in?([ AssetConstants::AssetFormat::VIDEO, AssetConstants::AssetFormat::ZIP ])
          next unless asset.assetable_id.blank? ||
                      (asset.assetable_type == "Chat::Message" && asset.assetable_id == message.id)

          attrs = { assetable_type: "Chat::Message", assetable_id: message.id }
          attrs[:type] = AssetConstants::AssetType::ATTACHMENT if asset.type == AssetConstants::AssetType::GENERAL
          asset.update!(attrs)
          attached << asset
        end

        message.association(:assets).reset if attached.any?
        attached
      end

      def build_user_content(text:, assets:, user:, include_inline_images:, provider_supports_vision:)
        attached = Array(assets).reject do |asset|
          asset.discarded? ||
            asset.type == AssetConstants::AssetType::TTS ||
            AssetConstants::AssetType.child_type?(asset.type)
        end
        return text if attached.empty?

        text_sections = [ text.to_s ]
        image_parts = []

        attached.each do |asset|
          label = Asset.clean_title(
            asset.title.presence || asset.name,
            type: asset.type,
            format: asset.format,
            storage_key: asset.storage_key
          )

          if asset.format == AssetConstants::AssetFormat::IMAGE
            if include_inline_images && provider_supports_vision
              data_uri = inline_image_data_uri(asset)
              if data_uri.present?
                image_parts << { type: "image_url", image_url: { url: data_uri } }
              else
                extracted = ensure_extracted_text(asset, user: user)
                text_sections << format_image_fallback(label, extracted)
              end
            else
              extracted = ensure_extracted_text(asset, user: user)
              text_sections << format_image_fallback(label, extracted)
            end
          elsif asset.format == AssetConstants::AssetFormat::DOC
            extracted = ensure_extracted_text(asset, user: user)
            if extracted.present?
              truncated = extracted.truncate(MAX_DOC_CHARS_PER_ATTACHMENT, omission: "…")
              text_sections << "[Attached file: #{label}]\n#{truncated}"
            else
              text_sections << "[Attached file: #{label}] (no readable text could be extracted)"
            end
          elsif asset.format == AssetConstants::AssetFormat::AUDIO
            transcript = ensure_audio_transcript(asset)
            if transcript.present?
              truncated = transcript.truncate(MAX_DOC_CHARS_PER_ATTACHMENT, omission: "…")
              text_sections << "[Attached audio: #{label}]\n#{truncated}"
            else
              text_sections << "[Attached audio: #{label}]"
            end
          end
        end

        combined_text = text_sections.compact_blank.join("\n\n")
        return [ { type: "text", text: combined_text }, *image_parts ] if image_parts.any?

        combined_text
      end

      def extract_document_text(asset, user: nil)
        return nil unless asset.storage_key.present?

        ext = (asset.extension.presence || File.extname(asset.name.to_s).delete(".")).to_s.downcase
        Dir.mktmpdir("chat-doc-") do |dir|
          local_path = File.join(dir, "source.#{ext.presence || 'bin'}")
          StorageService::Client.download(asset.storage_key, local_path)
          return nil unless File.exist?(local_path) && File.size(local_path).positive?

          text = if asset.format == AssetConstants::AssetFormat::DOC
            DocumentExtractionService.extract(
              file: File.open(local_path, "rb"),
              extension: ext,
              content_type: asset.mime_type
            )
          end

          if text.blank? && Ai::DocumentOcrService.supported?(ext)
            text = Ai::DocumentOcrService.extract(
              path: local_path,
              extension: ext,
              user: user,
              metadata: { flow: "chat_attachment", asset_id: asset.id }
            )
          end

          text.to_s.strip.presence
        end
      rescue StandardError => e
        Rails.logger.warn("#{LOG_PREFIX} extract_document_text failed for asset #{asset.id}: #{e.message}")
        nil
      end

      private

      def format_image_fallback(label, extracted)
        return "[Attached image: #{label}]\n#{extracted}" if extracted.present?

        "[Attached image: #{label}]"
      end

      def inline_image_data_uri(asset)
        return nil unless asset.storage_key.present?

        retried = false
        begin
          asset.reload if asset.persisted?
          ext = (asset.extension.presence || File.extname(asset.name.to_s).delete(".")).to_s.downcase

          Dir.mktmpdir("chat-img-") do |dir|
            local_path = File.join(dir, "source.#{ext.presence || 'jpg'}")
            StorageService::Client.download(asset.storage_key, local_path)
            return nil unless File.exist?(local_path)

            prepared = Ai::DocumentOcrService.prepare_image_bytes(path: local_path, extension: ext)
            return nil if prepared.nil?

            bytes = prepared[:bytes]
            return nil if bytes.blank? || bytes.bytesize > MAX_INLINE_IMAGE_BYTES

            encoded = Base64.strict_encode64(bytes)
            "data:#{prepared[:mime_type]};base64,#{encoded}"
          end
        rescue StorageService::Error => e
          unless retried
            retried = true
            retry
          end
          Rails.logger.warn("#{LOG_PREFIX} image download failed for asset #{asset.id}: #{e.message}")
          nil
        end
      rescue StandardError => e
        Rails.logger.warn("#{LOG_PREFIX} inline image encode failed for asset #{asset.id}: #{e.message}")
        nil
      end

      def ensure_extracted_text(asset, user:)
        return asset.extracted_text if asset.extracted_text.present?

        text = extract_document_text(asset, user: user)
        if text.present?
          begin
            asset.update!(extracted_text: text)
          rescue StandardError => e
            Rails.logger.warn("#{LOG_PREFIX} failed to cache extracted_text for asset #{asset.id}: #{e.message}")
          end
        end
        text
      rescue StandardError => e
        Rails.logger.warn("#{LOG_PREFIX} text extraction failed for asset #{asset.id}: #{e.message}")
        nil
      end

      def ensure_audio_transcript(asset)
        return asset.extracted_text if asset.extracted_text.present?
        return nil unless asset.storage_key.present?

        ext = (asset.extension.presence || File.extname(asset.name.to_s).delete(".")).to_s.downcase.presence || "m4a"
        transcript = nil
        Dir.mktmpdir("chat-audio-") do |dir|
          local_path = File.join(dir, "source.#{ext}")
          StorageService::Client.download(asset.storage_key, local_path)
          return nil unless File.exist?(local_path) && File.size(local_path).positive?

          File.open(local_path, "rb") do |audio_file|
            result = SpeechService::Client.speech_to_text_from_file(audio: audio_file)
            transcript = result[:text].to_s.strip.presence if result.is_a?(Hash) && result[:error].blank?
          end
        end

        if transcript.present?
          begin
            asset.update!(extracted_text: transcript)
          rescue StandardError => e
            Rails.logger.warn("#{LOG_PREFIX} failed to cache audio transcript for asset #{asset.id}: #{e.message}")
          end
        end
        transcript
      rescue StandardError => e
        Rails.logger.warn("#{LOG_PREFIX} audio transcription failed for asset #{asset.id}: #{e.message}")
        nil
      end
    end
  end
end
