# app/services/speech_service/base.rb

module SpeechService
  class Base
    def text_to_speech(text:, voice_name: nil)
      raise NotImplementedError, "#{self.class.name} does not support #text_to_speech"
    end

    def speech_to_text_from_file(audio:, language: nil)
      raise NotImplementedError, "#{self.class.name} does not support #speech_to_text_from_file"
    end

    def speech_to_text_from_url(audio_url:, language: nil)
      raise NotImplementedError, "#{self.class.name} does not support #speech_to_text_from_url"
    end

    def start_live_stt(language: nil, on_event:, socket: nil, custom_vocabulary: [])
      raise NotImplementedError, "#{self.class.name} does not support #start_live_stt"
    end
  end
end
