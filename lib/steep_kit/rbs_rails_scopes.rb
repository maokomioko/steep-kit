module SteepKit
  # Records ActiveRecord `scope` declarations (including scopes added via
  # ActiveSupport::Concern `included do` blocks, which rbs_rails misses) so
  # RbsRailsPostprocess can emit their class and relation signatures.
  module RbsRailsScopes
    class ScopeDef
      attr_reader :name, :parameters

      def initialize(name:, parameters:)
        @name = name
        @parameters = parameters
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && name == other.name && parameters == other.parameters
      end
      alias eql? ==

      def hash
        [self.class, name, parameters].hash
      end
    end

    @registry = Hash.new { |hash, key| hash[key] = [] }

    class << self
      def record(klass, name, body)
        return unless body.respond_to?(:parameters)

        @registry[klass] << ScopeDef.new(name: name.to_sym, parameters: body.parameters)
      end

      def scopes_for(klass)
        return @registry.fetch(klass, []) unless klass.respond_to?(:ancestors)

        chain = klass.ancestors.take_while { |mod| mod.is_a?(Class) && mod.name != 'ActiveRecord::Base' }
        abstracts = chain.drop(1).select { |mod| mod.respond_to?(:abstract_class?) && mod.abstract_class? }

        [klass, *abstracts].flat_map { |mod| @registry.fetch(mod, []) }
      end

      def reset!
        @registry.clear
      end

      def install!
        if defined?(::ActiveRecord::Scoping::Named::ClassMethods)
          prepend_hook
        elsif defined?(::ActiveSupport) && ::ActiveSupport.respond_to?(:on_load)
          ::ActiveSupport.on_load(:active_record) { ::SteepKit::RbsRailsScopes.install! }
        end
        nil
      end

      private

      def prepend_hook
        target = ::ActiveRecord::Scoping::Named::ClassMethods
        target.prepend(Hook) unless target.ancestors.include?(Hook)
      end
    end

    module Hook
      def scope(name, body, &)
        RbsRailsScopes.record(self, name, body)
        super
      end
    end
  end
end
