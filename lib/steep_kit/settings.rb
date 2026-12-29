require_relative 'boundaries/settings'
require_relative 'error'
require_relative 'macro_rule'

module SteepKit
  module Settings
    # Shared frozen base for option sections (`projections`, `checks`, `steep`, `rbs_rails`).
    class Section
      def self.attributes(*names)
        @members = names.freeze
        attr_reader(*names)
      end

      class << self
        attr_reader :members
      end

      def initialize(**values)
        @values = self.class.members.to_h { |key| [key, values.fetch(key)] }.freeze
        @values.each { |key, value| instance_variable_set(:"@#{key}", value) }
        freeze
      end

      def with(**overrides)
        self.class.new(**@values, **overrides)
      end

      def ==(other)
        other.is_a?(self.class) && @values == other.values
      end
      alias eql? ==

      def hash
        [self.class, @values].hash
      end

      protected

      attr_reader :values
    end

    def self.parse_section(name, raw, defaults, strings: [], custom: {})
      return defaults if raw.nil?
      raise Error, "#{name} must be a mapping" unless raw.is_a?(Hash)

      unknown = raw.keys - defaults.class.members
      raise Error, "#{name} has unknown keys: #{unknown.join(', ')}" if unknown.any?

      overrides = raw.to_h { |key, value| [key, validate_value(name, key, value, strings:, custom:)] }
      defaults.with(**overrides)
    end

    def self.validate_value(section, key, value, strings:, custom:)
      return custom[key].call(value) if custom.key?(key)
      return validate_string(section, key, value) if strings.include?(key)
      return value if [true, false].include?(value)

      raise Error, "#{section}.#{key} must be a boolean"
    end

    def self.validate_string(section, key, value)
      return nil if value.nil?
      raise Error, "#{section}.#{key} must be a non-empty string" unless value.is_a?(String) && !value.empty?

      value.freeze
    end
    private_class_method :validate_value, :validate_string

    class Projections < Section
      attributes :data_structs, :aliases, :attr_json, :action_mailer, :current_attributes, :macros

      def self.default
        new(
          data_structs: true,
          aliases: true,
          attr_json: false,
          action_mailer: false,
          current_attributes: false,
          macros: {}.freeze
        )
      end

      def self.parse(raw)
        Settings.parse_section(
          :projections,
          raw,
          default,
          custom: { macros: MacroRule.method(:parse_all) }
        )
      end
    end

    class Checks < Section
      attributes :rbs_collection, :lint_inline, :lint_shadowed_types, :lint_constant_access, :lint_boundaries, :projected_freshness

      def self.default
        new(
          rbs_collection: true,
          lint_inline: true,
          lint_shadowed_types: true,
          lint_constant_access: true,
          lint_boundaries: true,
          projected_freshness: true
        )
      end

      def self.parse(raw)
        Settings.parse_section(:checks, raw, default)
      end
    end

    class Steep < Section
      attributes :literal_constants,
                 :value_classes,
                 :alias_skip,
                 :extend_self,
                 :concern_class_methods,
                 :implicit_namespaces,
                 :signature_only_donors,
                 :index_signatures,
                 :compact_completed_typing,
                 :fast_group

      def self.default
        new(
          literal_constants: true,
          value_classes: true,
          alias_skip: true,
          extend_self: true,
          concern_class_methods: true,
          implicit_namespaces: true,
          signature_only_donors: true,
          index_signatures: true,
          compact_completed_typing: true,
          fast_group: nil
        )
      end

      def self.parse(raw)
        Settings.parse_section(:steep, raw, default, strings: %i[fast_group])
      end
    end

    class RbsRails < Section
      attributes :postgres_arrays,
                 :custom_type_rbs_type,
                 :pure_nilable_readers,
                 :concern_scopes,
                 :sti_relation_methods,
                 :dedupe_methods,
                 :path_helpers,
                 :scratch_suffix,
                 :command

      def self.default
        new(
          postgres_arrays: true,
          custom_type_rbs_type: true,
          pure_nilable_readers: true,
          concern_scopes: true,
          sti_relation_methods: true,
          dedupe_methods: true,
          path_helpers: true,
          scratch_suffix: '_rbs_scratch',
          command: nil
        )
      end

      def self.parse(raw)
        parsed = Settings.parse_section(
          :rbs_rails,
          raw,
          default,
          strings: %i[scratch_suffix command]
        )
        raise Error, 'rbs_rails.scratch_suffix must be a non-empty string' if parsed.scratch_suffix.nil?

        parsed
      end
    end
  end
end
