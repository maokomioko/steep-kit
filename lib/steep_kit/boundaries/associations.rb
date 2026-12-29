require_relative '../paths'

module SteepKit
  module Boundaries
    # Infers the class an Active Record association points at. Needs ActiveSupport; without it the first association
    # is an error, because its target cannot be checked.
    class Associations
      SINGULAR = %i[belongs_to has_one].to_set.freeze
      PLURAL = %i[has_many has_and_belongs_to_many].to_set.freeze
      MACROS = (SINGULAR | PLURAL).freeze

      attr_reader :errors

      def initialize(root:, inflections:)
        @root = root
        @inflections = inflections
        @errors = []
        @cache = {}
      end

      # Loads the configured inflections file now, whether or not any file has an association.
      def prepare
        available? if @inflections
      end

      def class_name(macro, name)
        return nil unless available?

        singular = SINGULAR.include?(macro)
        @cache[[singular, name]] ||= singular ? ActiveSupport::Inflector.camelize(name) : ActiveSupport::Inflector.classify(name)
      end

      private

      def available?
        return @available if defined?(@available)

        @available = load_inflector
      end

      def load_inflector
        return false unless inflections_readable?

        require 'active_support/inflector'
        load_inflections
      rescue LoadError
        @errors << 'ActiveSupport is not available, so association class names cannot be inferred (add activesupport to the bundle)'
        false
      end

      def inflections_readable?
        return true unless @inflections

        path = @root.join(@inflections)
        return refuse("boundaries.inflections does not exist: #{@inflections}") unless path.file?
        return refuse("boundaries.inflections resolves outside the repository root: #{@inflections}") unless Paths.within?(path.realpath, @root.realpath)

        true
      end

      def load_inflections
        load(@root.join(@inflections).to_s) if @inflections
        true
      rescue StandardError, ScriptError => e
        first_line = e.message.lines.first.to_s.chomp.sub(@root.join(@inflections).to_s, @inflections)
        refuse("boundaries.inflections #{@inflections} failed to load: #{e.class}: #{first_line}")
      end

      def refuse(message)
        @errors << message
        nil
      end
    end
  end
end
