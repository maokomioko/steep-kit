require 'prism'

module SteepKit
  module Boundaries
    # Turns an ERB template into Ruby that keeps every code character at its original line, so constant
    # references found in the Ruby keep their template line numbers once the wrapper line is subtracted.
    module ErbSkeleton
      extend self

      LINE_OFFSET = 1
      TAG = /<%%|%%>|<%#.*?%>|<%(?<open>==|=|-)?(?<code>.*?)(?<close>-)?%>/m

      # A `<%` that never closes.
      class Unterminated < StandardError
        attr_reader :line

        def initialize(line)
          super("unterminated ERB tag at line #{line}")
          @line = line
        end
      end

      def template?(path)
        path.end_with?('.erb')
      end

      def call(source)
        "def __erb__\n#{skeleton(source)}\nend\n"
      end

      private

      def skeleton(source)
        output = +''
        position = 0

        source.scan(TAG) do
          match = Regexp.last_match
          output << blank(source[position...match.begin(0)]) << tag(match)
          position = match.end(0)
        end

        output << text(source, position)
      end

      def text(source, position)
        rest = source[position..]
        opening = rest.index('<%')
        raise Unterminated, source[0...(position + opening)].count("\n") + 1 if opening

        blank(rest)
      end

      def tag(match)
        return blank(match[0]) unless match[:code]

        "#{blank("<%#{match[:open]}")}#{uncommented(match[:code])}#{blank(match[:close].to_s)}; "
      end

      # The closing `; ` must not land inside a Ruby comment, which would swallow the next tag on the line.
      def uncommented(code)
        return code unless code.include?('#')

        bytes = code.b
        comments = Prism.lex(code).value.map(&:first).select { |token| token.type == :COMMENT }

        comments.each do |token|
          range = token.location.start_offset...token.location.end_offset
          bytes[range] = blank(bytes[range])
        end

        bytes.force_encoding(code.encoding)
      end

      def blank(text)
        text.gsub(/[^\n]/, ' ')
      end
    end
  end
end
