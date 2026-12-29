require 'prism'
require 'rbs'
require_relative 'config'

module SteepKit
  # Resolves idiomatic `extend self` inside a module to `extend ::Enclosing::Module`
  # in the native RBS inline parser, avoiding MixinNonConstantModule diagnostics
  # while exposing singleton methods to Steep.
  module ExtendSelf
    def self.install!
      target = RBS::InlineParser::Parser
      target.prepend(self) unless target.ancestors.include?(self)
    end

    def parse_mixin_call(node)
      return super unless Config.steep_settings.extend_self && extend_self_call?(node)

      target_name = enclosing_module_name
      return super unless target_name

      current_module.members << RBS::AST::Ruby::Members::ExtendMember.new(
        buffer,
        node,
        target_name,
        nil
      )
    end

    private

    def extend_self_call?(node)
      node.name == :extend &&
        node.arguments&.arguments&.size == 1 &&
        node.arguments.arguments.first.is_a?(Prism::SelfNode) &&
        current_module.is_a?(RBS::AST::Ruby::Declarations::ModuleDecl)
    end

    def enclosing_module_name
      namespace = RBS::Namespace.root
      type_name = nil

      module_nesting.each do |decl|
        name = decl.is_a?(RBS::AST::Ruby::Declarations::ClassDecl) ? decl.class_name : decl.module_name
        type_name = name.with_prefix(namespace)
        namespace = type_name.to_namespace
      end
      type_name&.absolute!
    end
  end
end

SteepKit::ExtendSelf.install!
