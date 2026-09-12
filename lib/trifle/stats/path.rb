# frozen_string_literal: true

module Trifle
  module Stats
    # Public selector syntax; independent of the driver's storage encoding.
    module Path
      Segment = Struct.new(:value, :wildcard, :unescaped_star, keyword_init: true)

      module_function

      # A single scanner retains escape provenance until matching is complete.
      # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity
      def parse(path, syntax: :escaped)
        raise ArgumentError, 'unknown path syntax' unless %i[escaped legacy].include?(syntax)
        return [] if path.empty?

        if syntax == :legacy
          return path.split('.', -1).map do |value|
            Segment.new(value: value, wildcard: value == '*', unescaped_star: value.include?('*'))
          end
        end

        result = []
        value = +''
        star = false
        chars = path.each_char.to_a
        index = 0

        while index < chars.length
          char = chars[index]
          if char == '\\' && ['.', '*', '\\'].include?(chars[index + 1])
            index += 1
            value << chars[index]
          elsif char == '.'
            result << segment(value, star)
            value = +''
            star = false
          else
            value << char
            star ||= char == '*'
          end
          index += 1
        end

        result << segment(value, star)
      end
      # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity

      def segments(path, syntax: :escaped)
        parse(path, syntax: syntax).map(&:value)
      end

      # Block replacement avoids Ruby's replacement-string backslash expansion.
      def escape_segment(value)
        value.to_s.gsub(/[\\.*]/) { |char| "\\#{char}" }
      end

      def join(segments)
        segments.map { |value| escape_segment(value) }.join('.')
      end

      def render(segments)
        segments.map { |item| item.wildcard ? '*' : escape_segment(item.value) }.join('.')
      end

      # Retains the rejection of unescaped partial globs in expression paths.
      def wildcard?(path, syntax: :escaped)
        parse(path, syntax: syntax).any?(&:unescaped_star)
      end

      def escape_keys(value)
        return value unless value.is_a?(Hash)

        value.to_h { |key, nested| [escape_segment(key), escape_keys(nested)] }
      end

      def segment(value, star)
        Segment.new(value: value, wildcard: value == '*' && star, unescaped_star: star)
      end
      private_class_method :segment
    end
  end
end
