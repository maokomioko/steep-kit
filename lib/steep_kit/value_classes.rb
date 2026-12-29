require 'prism'
require 'rbs'
require_relative 'config'
require_relative 'literal_inference'

module SteepKit
  # Value classes built by `Data.define(...)` / `Struct.new(...)`: detection
  # shared by the projection and the lint, plus the prepend-patch on the
  # native inline parser that (1) reads `class CONST < Data.define(...)` as
  # `< ::Data` and `class CONST < Struct.new(...)` as `< ::Struct[untyped]`,
  # and (2) declares no constant for `CONST = Data.define(...)` directly inside
  # a class/module, because the DataStructs pass projects that CONST as a class.
  module ValueClasses
    SUPERCLASSES = {
      data: '::Data',
      struct: '::Struct[untyped]'
    }.freeze
    SUPER_TYPES = SUPERCLASSES.transform_values { |type| RBS::Parser.parse_type(type) }.freeze

    def self.install!
      target = RBS::InlineParser::Parser
      target.prepend(InlineParserPatch) unless target.ancestors.include?(InlineParserPatch)
    end

    # :data / :struct for a `Data.define(...)` / `Struct.new(...)` call (frozen or not), else nil.
    def self.kind(node)
      call = LiteralInference.unwrap_freeze(node)
      return unless call.is_a?(Prism::CallNode)

      case [LiteralInference.constant_path_names(call.receiver), call.name]
      in [['Data'], :define] then :data
      in [['Struct'], :new] then :struct
      else nil
      end
    end

    # :data / :struct for a `CONST = Data.define(...)` statement, else nil.
    def self.assignment_kind(statement)
      kind(statement.value) if statement.is_a?(Prism::ConstantWriteNode)
    end

    # Immediate body statements: the positions DataStructs projects from.
    def self.statements(node)
      body = node.is_a?(Prism::ProgramNode) ? node.statements : node.body
      body.is_a?(Prism::StatementsNode) ? body.body : []
    end

    module InlineParserPatch
      def parse_super_class(super_class_expr, inheritance_operator_loc)
        return super unless Config.steep_settings.value_classes

        kind = ValueClasses.kind(super_class_expr) or return super

        type = ValueClasses::SUPER_TYPES.fetch(kind)
        location = rbs_location(super_class_expr.location)

        RBS::AST::Ruby::Declarations::ClassDecl::SuperClass.new(
          location, rbs_location(inheritance_operator_loc), type.name, type_application(location, type.args)
        )
      end

      # Where DataStructs projects nothing, the assignment stays a constant.
      def parse_constant_declaration(node)
        return if Config.steep_settings.value_classes && ValueClasses.assignment_kind(node) && projected_position?(node)

        super
      end

      private

      def projected_position?(node)
        return false if module_nesting.empty?

        chain = [result.prism_result.value, *module_nesting.map(&:node), node]
        chain.each_cons(2).all? { |parent, child| ValueClasses.statements(parent).any? { |statement| statement.equal?(child) } }
      end

      # The `[untyped]` of `::Struct[untyped]`, anchored on the superclass expression.
      def type_application(location, type_args)
        return if type_args.empty?

        RBS::AST::Ruby::Annotations::TypeApplicationAnnotation.new(
          location:, prefix_location: location, type_args:, close_bracket_location: location, comma_locations: []
        )
      end
    end
  end
end

SteepKit::ValueClasses.install!
