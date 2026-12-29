require 'prism'
require_relative 'value_classes'

module SteepKit
  # Tracks Ruby instance-method visibility inside a class or module body:
  # bare toggles (`private`/`protected`/`public`), inline modifiers
  # (`private def foo`), and symbol arguments (`private :foo, :bar`).
  module Visibility
    MODIFIERS = %i[public protected private].freeze

    def self.instance_visibilities(node)
      return {} unless node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)

      current = :public
      visibilities = {}

      ValueClasses.statements(node).each do |statement|
        current = apply_statement(statement, current, visibilities)
      end
      visibilities
    end

    def self.apply_statement(statement, current, visibilities)
      if statement.is_a?(Prism::DefNode) && statement.receiver.nil?
        visibilities[statement.name] = current
        return current
      end

      return current unless modifier_call?(statement)

      args = statement.arguments&.arguments
      return statement.name if args.nil?

      apply_modifier_arguments(statement.name, args, visibilities)
      current
    end

    def self.apply_modifier_arguments(visibility, args, visibilities)
      if args.one? && args.first.is_a?(Prism::DefNode) && args.first.receiver.nil?
        visibilities[args.first.name] = visibility
      else
        args.grep(Prism::SymbolNode).each { |sym| visibilities[sym.unescaped.to_sym] = visibility }
      end
    end

    def self.modifier_call?(statement)
      statement.is_a?(Prism::CallNode) && statement.receiver.nil? && MODIFIERS.include?(statement.name)
    end
    private_class_method :apply_statement, :apply_modifier_arguments, :modifier_call?
  end
end
