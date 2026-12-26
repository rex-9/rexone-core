# frozen_string_literal: true

# app/services/speech_service/live_transcript_guard.rb
#
# Protects live streaming captions from upstream ASR repetition loops (seen
# during silence, pause/resume, and unstable networks) and broken UTF-8 bytes
# such as U+FFFD replacement characters. Works for both space-delimited speech
# (English) and spaceless scripts (Burmese, CJK, Thai).
module SpeechService
  class LiveTranscriptGuard
    MIN_REPEAT_COUNT = 4
    POISON_REPEAT_COUNT = 6
    DROP_LOOP_RATIO = 0.6
    MAX_NGRAM_WORDS = 8
    MAX_CROSS_TURN_REPEAT_STREAK = 3
    CROSS_TURN_MAX_LENGTH = 60
    SPACELESS_LOOP_REGEX = /(.{3,30}?)\1{3,}/u
    CONTROL_CHAR_REGEX = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/

    class << self
      def sanitize_utterance(raw_text)
        cleaned = normalize_encoding(raw_text)
        return empty_result if cleaned.empty?

        word_pass = collapse_word_ngram_loops(cleaned)
        cluster_pass = collapse_spaceless_loops(word_pass[:text])

        loop_detected = word_pass[:loop_detected] || cluster_pass[:loop_detected]
        max_repeat = [ word_pass[:max_repeat], cluster_pass[:max_repeat] ].max
        loop_ratio = [ word_pass[:loop_ratio], cluster_pass[:loop_ratio] ].max

        if loop_detected && loop_ratio >= DROP_LOOP_RATIO
          return {
            text: "",
            loop_detected: true,
            poisoned: true,
            dropped: true
          }
        end

        {
          text: cluster_pass[:text].strip,
          loop_detected: loop_detected,
          poisoned: max_repeat >= POISON_REPEAT_COUNT,
          dropped: false
        }
      end

      def normalize_encoding(raw_text)
        raw_text.to_s
                .encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
                .delete("\uFFFD")
                .gsub(CONTROL_CHAR_REGEX, "")
                .gsub(/[^\S\n]+/, " ")
                .strip
      end

      private

      def empty_result
        { text: "", loop_detected: false, poisoned: false, dropped: false }
      end

      def normalize_token(token)
        token.to_s.downcase.gsub(/\A[\p{P}\p{S}]+|[\p{P}\p{S}]+\z/, "")
      end

      def collapse_word_ngram_loops(text)
        tokens = text.split(/\s+/)
        total_tokens = tokens.length
        return { text: text, loop_detected: false, max_repeat: 1, loop_ratio: 0.0 } if total_tokens < MIN_REPEAT_COUNT

        normalized = tokens.map { |tok| normalize_token(tok) }
        max_n = [ MAX_NGRAM_WORDS, total_tokens / MIN_REPEAT_COUNT ].min
        loop_detected = false
        max_repeat = 1
        repeated_tokens = 0

        (1..max_n).each do |n|
          output_tokens = []
          output_norm = []
          idx = 0

          while idx < tokens.length
            if idx + (n * MIN_REPEAT_COUNT) <= tokens.length
              pattern = normalized[idx, n]
              if pattern.any?(&:present?)
                count = 1
                while idx + ((count + 1) * n) <= tokens.length &&
                      normalized[idx + (count * n), n] == pattern
                  count += 1
                end

                if count >= MIN_REPEAT_COUNT
                  loop_detected = true
                  max_repeat = [ max_repeat, count ].max
                  repeated_tokens += n * count
                  output_tokens.concat(tokens[idx, n])
                  output_norm.concat(pattern)
                  idx += n * count
                  next
                end
              end
            end

            output_tokens << tokens[idx]
            output_norm << normalized[idx]
            idx += 1
          end

          tokens = output_tokens
          normalized = output_norm
          break if tokens.length < MIN_REPEAT_COUNT
        end

        ratio = total_tokens.positive? ? (repeated_tokens.to_f / total_tokens) : 0.0
        {
          text: tokens.join(" "),
          loop_detected: loop_detected,
          max_repeat: max_repeat,
          loop_ratio: [ ratio, 1.0 ].min
        }
      end

      def collapse_spaceless_loops(text)
        non_space_len = text.gsub(/\s+/, "").length
        return { text: text, loop_detected: false, max_repeat: 1, loop_ratio: 0.0 } if non_space_len < 12

        loop_detected = false
        max_repeat = 1
        repeated_chars = 0

        collapsed = text.gsub(SPACELESS_LOOP_REGEX) do |matched|
          unit = Regexp.last_match(1)
          repeat_count = unit.length.positive? ? (matched.length / unit.length) : 1
          if repeat_count >= MIN_REPEAT_COUNT
            loop_detected = true
            max_repeat = [ max_repeat, repeat_count ].max
            repeated_chars += matched.length
            unit
          else
            matched
          end
        end

        ratio = non_space_len.positive? ? (repeated_chars.to_f / non_space_len) : 0.0
        {
          text: collapsed,
          loop_detected: loop_detected,
          max_repeat: max_repeat,
          loop_ratio: [ ratio, 1.0 ].min
        }
      end
    end

    def initialize
      reset!
    end

    def reset!
      @last_normalized_final = nil
      @repeat_streak = 0
    end

    def check_partial(raw_text)
      self.class.sanitize_utterance(raw_text)
    end

    def check_final(raw_text)
      result = self.class.sanitize_utterance(raw_text)
      return result if result[:text].blank?

      normalized = normalize_for_streak(result[:text])
      if normalized.present? && normalized == @last_normalized_final && normalized.length <= CROSS_TURN_MAX_LENGTH
        @repeat_streak += 1
        if @repeat_streak >= MAX_CROSS_TURN_REPEAT_STREAK
          return {
            text: "",
            loop_detected: true,
            poisoned: true,
            dropped: true
          }
        end
      else
        @last_normalized_final = normalized
        @repeat_streak = 1
      end

      result
    end

    private

    def normalize_for_streak(text)
      text.to_s.downcase.gsub(/[\p{P}\p{S}\s]+/, "")
    end
  end
end
