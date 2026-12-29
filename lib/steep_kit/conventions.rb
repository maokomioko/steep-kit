require_relative 'error'

module SteepKit
  class Conventions
    CONSTANT_PATH = /\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/
    CONSTANT_NAME = /\A[A-Z]\w*\z/
    METHOD_NAME = /\A[a-z_]\w*[!?=]?\z/
    MIXIN_KEYS = %i[class_methods aliases nested_classes].freeze
    ALIAS_ALLOWED_KEYS = %i[for alias to require_typed].freeze
    ALIAS_REQUIRED_KEYS = %i[for alias to].freeze
    NESTED_CLASS_ALLOWED_KEYS = %i[for name superclass include extend].freeze
    NESTED_CLASS_REQUIRED_KEYS = %i[for name].freeze

    class ClassMethodRule
      attr_reader :mixin, :extension

      def self.parse(entry)
        case entry
        when String
          mixin = Conventions.absolute_name('mixins.class_methods', entry)
          new(mixin:, extension: "#{mixin}::ClassMethods".freeze)
        when Hash
          parse_mapping(entry)
        else
          raise Error, 'mixins.class_methods entries must be strings or mappings'
        end
      end

      def self.parse_mapping(entry)
        Conventions.validate_entry_keys!(
          'mixins.class_methods',
          entry,
          required: %i[include extend],
          allowed: %i[include extend]
        )

        new(
          mixin: Conventions.absolute_name('mixins.class_methods include', entry[:include]),
          extension: Conventions.absolute_name('mixins.class_methods extend', entry[:extend])
        )
      end
      private_class_method :parse_mapping

      def initialize(mixin:, extension:)
        @mixin = mixin
        @extension = extension
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && mixin == other.mixin && extension == other.extension
      end
      alias eql? ==

      def hash
        [mixin, extension].hash
      end
    end

    class AliasRule
      attr_reader :on, :alias_name, :target_name, :require_typed

      def self.parse(entry)
        normalized = Conventions.normalize_target_key('mixins.aliases', entry)
        Conventions.validate_entry_keys!(
          'mixins.aliases',
          normalized,
          required: ALIAS_REQUIRED_KEYS,
          allowed: ALIAS_ALLOWED_KEYS
        )

        require_typed = normalized.fetch(:require_typed, false)
        raise Error, 'mixins.aliases require_typed must be a boolean' unless [true, false].include?(require_typed)

        new(
          on: Conventions.absolute_name('mixins.aliases for', normalized[:for]),
          alias_name: Conventions.method_name('mixins.aliases alias', normalized[:alias]),
          target_name: Conventions.method_name('mixins.aliases to', normalized[:to]),
          require_typed:
        )
      end

      def initialize(on:, alias_name:, target_name:, require_typed:)
        @on = on
        @alias_name = alias_name
        @target_name = target_name
        @require_typed = require_typed
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [on, alias_name, target_name, require_typed] == [other.on, other.alias_name, other.target_name, other.require_typed]
      end
      alias eql? ==

      def hash
        [on, alias_name, target_name, require_typed].hash
      end
    end

    class NestedClassRule
      attr_reader :on, :name, :superclass, :includes, :extends

      def self.parse(entry)
        normalized = Conventions.normalize_target_key('mixins.nested_classes', entry)
        Conventions.validate_entry_keys!(
          'mixins.nested_classes',
          normalized,
          required: NESTED_CLASS_REQUIRED_KEYS,
          allowed: NESTED_CLASS_ALLOWED_KEYS
        )

        new(
          on: Conventions.absolute_name('mixins.nested_classes for', normalized[:for]),
          name: Conventions.constant_name('mixins.nested_classes name', normalized[:name]),
          superclass: (Conventions.absolute_name('mixins.nested_classes superclass', normalized[:superclass]) if normalized[:superclass]),
          includes: parse_modules('include', normalized[:include]),
          extends: parse_modules('extend', normalized[:extend])
        )
      end

      def self.parse_modules(key, value)
        return [].freeze if value.nil?
        raise Error, "mixins.nested_classes #{key} must be an array" unless value.is_a?(Array)

        value.map { |name| Conventions.absolute_name("mixins.nested_classes #{key}", name) }.uniq.freeze
      end
      private_class_method :parse_modules

      def initialize(on:, name:, superclass:, includes:, extends:)
        @on = on
        @name = name
        @superclass = superclass
        @includes = includes
        @extends = extends
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [on, name, superclass, includes, extends] == [other.on, other.name, other.superclass, other.includes, other.extends]
      end
      alias eql? ==

      def hash
        [on, name, superclass, includes, extends].hash
      end
    end

    attr_reader :class_methods, :aliases, :nested_classes, :superclasses

    def self.current
      @current ||= new
    end

    def self.install(conventions)
      @current = conventions
    end

    def self.parse(mixins: nil, superclasses: nil)
      parsed_mixins = parse_mixins(mixins)

      new(
        class_methods: parsed_mixins[:class_methods],
        aliases: parsed_mixins[:aliases],
        nested_classes: parsed_mixins[:nested_classes],
        superclasses: parse_superclasses(superclasses)
      )
    end

    def self.normalize_target_key(label, entry)
      raise Error, "#{label} entries must be mappings" unless entry.is_a?(Hash)
      raise Error, "#{label} entries cannot set both for and on" if entry.key?(:for) && entry.key?(:on)
      return entry unless entry.key?(:on)

      entry.merge(for: entry[:on]).tap { |normalized| normalized.delete(:on) }
    end

    def self.validate_entry_keys!(label, entry, required:, allowed:)
      raise Error, "#{label} entries must be mappings" unless entry.is_a?(Hash)

      unknown = entry.keys - allowed
      missing = required - entry.keys
      raise Error, unknown_keys_message(label, unknown) if unknown.any?
      raise Error, "#{label} entries are missing: #{missing.join(', ')}" if missing.any?
    end

    def self.unknown_keys_message(label, unknown)
      hint = unknown.include?(true) ? ' (YAML parses unquoted `on:` as boolean `true`; use `for:`)' : ''
      "#{label} entries have unknown keys: #{unknown.join(', ')}#{hint}"
    end

    def self.absolute_name(key, value)
      raise Error, "#{key} must be a constant path: #{value.inspect}" unless value.is_a?(String) && value.match?(CONSTANT_PATH)

      "::#{value.delete_prefix('::')}".freeze
    end

    def self.constant_name(key, value)
      raise Error, "#{key} must be a constant name: #{value.inspect}" unless value.is_a?(String) && value.match?(CONSTANT_NAME)

      value.to_sym
    end

    def self.method_name(key, value)
      text = value.is_a?(Symbol) ? value.to_s : value
      raise Error, "#{key} must be a method name: #{value.inspect}" unless text.is_a?(String) && text.match?(METHOD_NAME)

      text.to_sym
    end

    def self.parse_mixins(mixins)
      return { class_methods: [], aliases: [], nested_classes: [] } if mixins.nil?
      raise Error, 'mixins must be a mapping' unless mixins.is_a?(Hash)

      unknown = mixins.keys - MIXIN_KEYS
      raise Error, "mixins has unknown keys: #{unknown.join(', ')}" if unknown.any?

      {
        class_methods: parse_list('mixins.class_methods', mixins[:class_methods], ClassMethodRule),
        aliases: parse_list('mixins.aliases', mixins[:aliases], AliasRule),
        nested_classes: parse_list(
          'mixins.nested_classes',
          mixins[:nested_classes],
          NestedClassRule
        )
      }
    end

    def self.parse_list(label, entries, rule_class)
      return [] if entries.nil?
      raise Error, "#{label} must be an array" unless entries.is_a?(Array)

      entries.map { |entry| rule_class.parse(entry) }
    end

    def self.parse_superclasses(superclasses)
      return {} if superclasses.nil?
      raise Error, 'superclasses must be a mapping' unless superclasses.is_a?(Hash)

      superclasses.to_h do |expression, superclass|
        source = expression.to_s.delete_prefix('::')
        raise Error, 'superclasses keys cannot be empty' if source.empty?

        [source.freeze, absolute_name("superclasses #{source}", superclass)]
      end
    end

    private_class_method :parse_mixins, :parse_list, :parse_superclasses, :unknown_keys_message

    def initialize(class_methods: [], aliases: [], nested_classes: [], superclasses: {})
      @class_methods = class_methods.freeze
      @aliases = aliases.freeze
      @nested_classes = nested_classes.freeze
      @superclasses = superclasses.freeze
      freeze
    end

    def superclass_for(expression)
      superclasses[expression.delete_prefix('::')]
    end

    def empty_mixins?
      class_methods.empty? && aliases.empty? && nested_classes.empty?
    end
  end
end
