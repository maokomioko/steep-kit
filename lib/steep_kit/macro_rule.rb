require 'rbs'
require_relative 'error'

module SteepKit
  module Settings
    class MacroRule
      ALLOWED_KEYS = %i[members per_symbol_arg].freeze
      SAMPLE_NAME = 'sample_name'.freeze
      SAMPLE_CLASS = 'SampleClass'.freeze

      attr_reader :name, :declarations, :per_symbol_arg

      def self.parse_all(raw)
        return {}.freeze if raw.nil?
        raise Error, 'projections.macros must be a mapping' unless raw.is_a?(Hash)

        raw.to_h { |key, entry| parse_entry(key, entry) }.freeze
      end

      def self.parse_entry(key, entry)
        name = validate_name(key)
        validate_entry!(name, entry)

        declarations = parse_templates("projections.macros.#{name}.members", entry[:members])
        per_symbol_arg = parse_templates("projections.macros.#{name}.per_symbol_arg", entry[:per_symbol_arg])
        raise Error, "projections.macros.#{name} must define members or per_symbol_arg" if declarations.empty? && per_symbol_arg.empty?

        [name.to_sym, new(name: name.to_sym, declarations:, per_symbol_arg:)]
      end

      def self.validate_name(key)
        name = key.to_s
        raise Error, "projections.macros name must be a method name: #{key.inspect}" unless name.match?(/\A[a-z_]\w*[!?=]?\z/)

        name
      end

      def self.validate_entry!(name, entry)
        raise Error, "projections.macros.#{name} must be a mapping" unless entry.is_a?(Hash)

        unknown = entry.keys - ALLOWED_KEYS
        raise Error, "projections.macros.#{name} has unknown keys: #{unknown.join(', ')}" if unknown.any?
      end

      def self.parse_templates(label, raw)
        return [].freeze if raw.nil?
        raise Error, "#{label} must be an array" unless raw.is_a?(Array)

        raw.map do |template|
          raise Error, "#{label} entries must be non-empty strings" unless template.is_a?(String) && !template.empty?

          validate_template!(label, template)
          template.freeze
        end.freeze
      end

      def self.validate_template!(label, template)
        rendered = template.gsub('{{name}}', SAMPLE_NAME).gsub('{{class}}', SAMPLE_CLASS)
        RBS::Parser.parse_signature("class #{SAMPLE_CLASS}\n  #{rendered}\nend\n")
      rescue RBS::ParsingError => e
        raise Error, "#{label} contains invalid RBS `#{template}`: #{e.message.lines.first&.strip}"
      end
      private_class_method :parse_entry, :validate_name, :validate_entry!, :parse_templates, :validate_template!

      def initialize(name:, declarations:, per_symbol_arg:)
        @name = name
        @declarations = declarations
        @per_symbol_arg = per_symbol_arg
        freeze
      end
    end
  end
end
