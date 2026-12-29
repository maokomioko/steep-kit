module SteepKit
  module Settings
    # Shared frozen base for option sections (`projections`, `checks`, `steep`, `rbs_rails`, `boundaries`).
    class Section
      def self.attributes(*names)
        @members = names.freeze
        attr_reader(*names)
      end

      class << self
        attr_reader :members
      end

      def initialize(**values)
        validate_keys!(values)

        @values = self.class.members.to_h { |key| [key, values.fetch(key)] }.freeze
        @values.each { |key, value| instance_variable_set(:"@#{key}", value) }
        freeze
      end

      def with(**overrides)
        self.class.new(**@values, **overrides)
      end

      def to_h
        @values.dup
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

      private

      def validate_keys!(values)
        unknown = values.keys - self.class.members
        raise ArgumentError, "unknown keyword: #{unknown.map(&:inspect).join(', ')}" if unknown.any?

        missing = self.class.members - values.keys
        raise ArgumentError, "missing keyword: #{missing.map(&:inspect).join(', ')}" if missing.any?
      end
    end
  end
end
