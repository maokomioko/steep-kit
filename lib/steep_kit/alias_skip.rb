require 'prism'
require 'rbs'
require_relative 'config'
require_relative 'value_classes'

module SteepKit
  # The inline parser has no alias visitor: consume the Aliases pass's
  # `# @rbs skip` above a class-body alias, or it is reported unused.
  module AliasSkip
    def self.install!
      target = RBS::InlineParser::Parser
      target.prepend(self) unless target.ancestors.include?(self)
    end

    # An alias has nothing else to visit.
    def visit_alias_method_node(node)
      skip_node?(node) if Config.steep_settings.alias_skip && class_body_statement?(node)
      nil
    end

    def visit_call_node(node)
      return if skip_alias_method?(node)

      super
    end

    private

    def skip_alias_method?(node)
      Config.steep_settings.alias_skip && node.receiver.nil? && node.name == :alias_method && class_body_statement?(node) && skip_node?(node)
    end

    def class_body_statement?(node)
      scope = current_module or return false

      ValueClasses.statements(scope.node).any? { |statement| statement.equal?(node) }
    end
  end
end

SteepKit::AliasSkip.install!
