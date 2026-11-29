require 'prism'
require 'rbs'
require_relative 'conventions'

module SteepKit
  module DynamicSuperclasses
    def self.install!
      target = RBS::InlineParser::Parser
      target.prepend(InlineParserPatch) unless target.ancestors.include?(InlineParserPatch)
    end

    module InlineParserPatch
      def parse_super_class(super_class_expr, inheritance_operator_loc)
        return super unless super_class_expr.is_a?(Prism::CallNode)

        superclass = Conventions.current.superclass_for(super_class_expr.slice) or return super

        RBS::AST::Ruby::Declarations::ClassDecl::SuperClass.new(
          rbs_location(super_class_expr.location), rbs_location(inheritance_operator_loc), RBS::TypeName.parse(superclass), nil
        )
      end
    end
  end
end

SteepKit::DynamicSuperclasses.install!
