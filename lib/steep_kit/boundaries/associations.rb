module SteepKit
  module Boundaries
    # Infers the class an Active Record association points at. Needs ActiveSupport; without it the first association
    # is an error, because its target cannot be checked.
    class Associations
      SINGULAR = %i[belongs_to has_one].freeze
      PLURAL = %i[has_many has_and_belongs_to_many].freeze
      MACROS = (SINGULAR + PLURAL).freeze

      attr_reader :errors

      def initialize(root:, inflections:)
        @root = root
        @inflections = inflections
        @errors = []
      end

      def class_name(macro, name)
        return nil unless available?

        SINGULAR.include?(macro) ? ActiveSupport::Inflector.camelize(name) : ActiveSupport::Inflector.classify(name)
      end

      private

      def available?
        return @available if defined?(@available)

        @available = load_inflector
      end

      def load_inflector
        require 'active_support/inflector'
        load_inflections
        true
      rescue LoadError
        @errors << 'ActiveSupport is not available, so association class names cannot be inferred (add activesupport to the bundle)'
        false
      end

      def load_inflections
        return unless @inflections

        load(@root.join(@inflections).to_s)
      rescue StandardError, ScriptError => e
        @errors << "boundaries.inflections #{@inflections} failed to load: #{e.class}: #{e.message}"
      end
    end
  end
end
