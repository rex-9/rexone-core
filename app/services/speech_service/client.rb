# frozen_string_literal: true

# app/services/speech_service/client.rb

module SpeechService
  class Client
    class << self
      def speech_to_text_from_file(audio:, language: nil)
        stt_provider.speech_to_text_from_file(audio: audio, language: language)
      end

      def speech_to_text_from_url(audio_url:, language: nil)
        stt_provider.speech_to_text_from_url(audio_url: audio_url, language: language)
      end

      # TTS stays on Azure regardless of the STT provider switch.
      # Strip Markdown formatting so voices never read out symbols or raw URLs.
      def text_to_speech(text:, voice_name: nil)
        clean_text = sanitize_for_speech(text)
        azure_provider.text_to_speech(text: clean_text, voice_name: voice_name)
      end

      # Converts Markdown-formatted AI responses into clean spoken text.
      def sanitize_for_speech(raw)
        s = raw.to_s.dup
        return "" if s.strip.empty?

        s.gsub!(/\r\n?/, "\n")
        s.gsub!(/```[a-zA-Z0-9_-]*\n?/, "")
        s.gsub!(/```/, "")
        s.gsub!(/!\[([^\]]*)\]\([^)]*\)/, '\1')
        s.gsub!(/\[([^\]]+)\]\([^)]*\)/, '\1')
        s.gsub!(%r{https?://\S+}, "")
        s.gsub!(/`([^`]+)`/, '\1')
        s.gsub!(/^\s*(?:[-*_]\s*){3,}$/, "")
        s.gsub!(/^\s*\|?(?:\s*:?-+:?\s*\|)+\s*:?-+:?\s*\|?\s*$/, "")
        s.gsub!(/^\s*\|/, "")
        s.gsub!(/\|\s*$/, "")
        s.gsub!(/\s*\|\s*/, ", ")
        s.gsub!(/^\s{0,3}\#{1,6}\s+(.+?)\s*\#*\s*$/) do
          heading = Regexp.last_match(1).strip
          heading.end_with?(".", "!", "?", "။") ? heading : "#{heading}."
        end
        s.gsub!(/^\s*>\s?/, "")
        s.gsub!(/^\s*[-*•]\s*\[[ xX]\]\s*/, "")
        s.gsub!(/^\s*[-*•]\s+/, "")
        s.gsub!(/^\s*\d+\.\s+/, "")
        s.gsub!(/\*\*(.+?)\*\*/m, '\1')
        s.gsub!(/__(.+?)__/m, '\1')
        s.gsub!(/~~(.+?)~~/m, '\1')
        s.gsub!(/(?<!\w)\*([^*\n]+)\*(?!\w)/, '\1')
        s.gsub!(/(?<!\w)_([^_\n]+)_(?!\w)/, '\1')
        s.gsub!(/[*_`~#]/, "")
        s.gsub!(/\n{3,}/, "\n\n")
        s.gsub!(/[ \t]{2,}/, " ")
        s.strip
      end

      def start_live_stt(language: nil, on_event:, socket: nil, custom_vocabulary: [])
        stt_provider.start_live_stt(
          language: language,
          on_event: on_event,
          socket: socket,
          custom_vocabulary: custom_vocabulary
        )
      end

      def enqueue_message_tts(message)
        message.metadata.tts_status = Chat::Message::STATUSES[:queued]
        message.metadata.tts_error = nil
        message.save!

        job = Speech::ProcessTtsJob.perform_later(message.id)
        { message: message, job_id: job.job_id }
      end

      def live_transcribe_route
        case active_stt_provider_key
        when "gemini"
          { provider: AiConstants::Provider::GEMINI, model: SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_LIVE_MODEL).to_s.strip }
        else
          { provider: AiConstants::Provider::AZURE, model: "azure-speech" }
        end
      end

      def batch_transcribe_route
        case active_stt_provider_key
        when "gemini"
          { provider: AiConstants::Provider::GEMINI, model: SettingService.get(SettingConstants::Keys::SPEECH_GEMINI_STT_MODEL).to_s.strip }
        else
          { provider: AiConstants::Provider::AZURE, model: "azure-speech" }
        end
      end

      def active_stt_provider_key
        case SettingService.get(SettingConstants::Keys::SPEECH_STT_PROVIDER).to_s.downcase
        when "azure" then "azure"
        else "gemini"
        end
      end

      private

      def stt_provider
        case active_stt_provider_key
        when "azure" then azure_provider
        else gemini_provider
        end
      end

      def azure_provider
        @azure_provider ||= AzureSpeech.new
      end

      def gemini_provider
        @gemini_provider ||= GeminiSpeech.new
      end
    end
  end
end
