require 'psych'
require_relative 'yaml_slots'

module SteepKit
  module Boundaries
    # Reads one YAML file for the names under the given keys: no ERB, no object loading, every document.
    class YamlScanner
      ERB_HINT = ' (ERB is not evaluated; add the file to boundaries.exclude if it is a template)'.freeze

      def initialize(root:)
        @root = root
      end

      # A YamlSlots::Read: the names and slots of the file, or the error that stopped the read.
      def call(path, keys)
        source = @root.join(path).read(encoding: 'UTF-8')
        return failure("#{path}: invalid UTF-8") unless source.valid_encoding?

        YamlSlots.new(path:, keys:).call(Psych.parse_stream(source))
      rescue Psych::SyntaxError => e
        failure("#{path}:#{e.line}: syntax error: #{e.problem}#{ERB_HINT if source.include?('<%')}")
      rescue SystemCallError, EncodingError => e
        failure("#{path}: cannot read: #{e.message}")
      end

      private

      def failure(message)
        YamlSlots::Read.new(errors: [message], fatal: true)
      end
    end
  end
end
