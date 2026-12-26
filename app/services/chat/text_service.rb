# frozen_string_literal: true

# app/services/chat/text_service.rb
module Chat
  class TextService
    DEFAULT_MAX_CHARS = AiConstants::Defaults::MESSAGE_MAX_CHARS
    MIN_SPLIT_RATIO = 0.4
    SENTENCE_BOUNDARY = /[.!?]\s|။\s*/
    FENCE_LINE = /^[ \t]*```[^\n]*$/

    class << self
      # Split text into sequential chunks within max_chars respecting natural boundaries
      # (paragraphs -> linebreaks -> sentences -> words -> hard cuts) and keeping
      # Markdown fenced code blocks balanced across chunks without data loss.
      def chunk(text, max_chars: DEFAULT_MAX_CHARS)
        return [] if text.blank?

        text = text.to_s.strip
        return [ text ] if text.length <= max_chars

        min_split = (max_chars * MIN_SPLIT_RATIO).to_i
        chunks = []
        remaining = text

        while remaining.length > max_chars
          split_point = best_split_point(remaining, max_chars, min_split)
          candidate = remaining[0...split_point]
          fence_info = open_fence_in(candidate)

          if fence_info && fence_info[:offset] >= min_split && fence_info[:offset].positive?
            split_point = fence_info[:offset]
            chunk_part = remaining[0...split_point].rstrip
            remaining = remaining[split_point..].to_s.lstrip
          elsif fence_info
            chunk_part = "#{candidate.rstrip}\n```"
            tail = remaining[split_point..].to_s.strip
            fence_prefix = "#{fence_info[:line]}\n"
            remaining = if tail.present? && fence_prefix.length < max_chars
              "#{fence_prefix}#{tail}"
            else
              tail
            end
          else
            chunk_part = candidate.strip
            remaining = remaining[split_point..].to_s.strip
          end

          chunks << chunk_part unless chunk_part.empty?
        end

        chunks << remaining unless remaining.empty?
        chunks
      end

      # Stitch multi-part chunks sharing the same split_id into a single unified text string
      def stitch(messages)
        messages.map(&:content).join("\n\n")
      end

      private

      def best_split_point(text, max_chars, min_split)
        find_split_point(text, max_chars, "\n\n", min_split) ||
          find_split_point(text, max_chars, "\n", min_split) ||
          find_sentence_split_point(text, max_chars, min_split) ||
          find_split_point(text, max_chars, " ", min_split) ||
          find_split_point(text, max_chars, "\n\n", 0) ||
          find_split_point(text, max_chars, "\n", 0) ||
          find_sentence_split_point(text, max_chars, 0) ||
          find_split_point(text, max_chars, " ", 0) ||
          max_chars
      end

      def find_split_point(text, max_chars, delimiter, min_split)
        sub = text[0...max_chars]
        idx = sub.rindex(delimiter)
        return nil unless idx && idx >= min_split && idx.positive?

        idx + delimiter.length
      end

      def find_sentence_split_point(text, max_chars, min_split)
        sub = text[0...max_chars]
        matches = sub.to_enum(:scan, SENTENCE_BOUNDARY).map { Regexp.last_match.end(0) }
        candidate = matches.last
        candidate if candidate && candidate >= min_split && candidate.positive?
      end

      # Returns { offset:, line: } for the unclosed opening fence if chunk has an odd fence count.
      def open_fence_in(text)
        fences = []
        offset = 0
        text.each_line do |line|
          if line.match?(FENCE_LINE)
            fences << { offset: offset, line: line.strip }
          end
          offset += line.length
        end

        fences.last if fences.length.odd?
      end
    end
  end
end
