require 'prism'
require 'rbs'
require_relative 'literal_inference'
require_relative 'mixin_inference'
require_relative 'rbs_builder'
require_relative 'settings'
require_relative 'source_analysis'
require_relative 'value_classes'

module SteepKit
  # Projection passes: each inspects one analysed source file and contributes
  # classic-RBS members for runtime conventions the native inline parser
  # cannot see. Contributions are merged per namespace and written as
  # reopenings under the configured projected root.
  module Passes
    class Contribution
      attr_reader :segments, :members, :super_class

      def initialize(segments:, members:, super_class: nil)
        @segments = segments
        @members = members
        @super_class = super_class
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [segments, members, super_class] == [other.segments, other.members, other.super_class]
      end
      alias eql? ==

      def hash
        [self.class, segments, members, super_class].hash
      end
    end

    B = RbsBuilder

    def self.instance_defs(members)
      members.select { |member| member.is_a?(RBS::AST::Ruby::Members::DefMember) && member.instance? }
    end

    def self.instance_def_names(members)
      instance_defs(members).map(&:name)
    end

    def self.singleton_def_names(members)
      members.select { |member| member.is_a?(RBS::AST::Ruby::Members::DefMember) && member.singleton? }.map(&:name)
    end

    # Opt-in pass for the `attr_json` gem's runtime accessors.
    class AttrJson
      TYPES = {
        string: '::String',
        text: '::String',
        integer: '::Integer',
        big_integer: '::Integer',
        float: '::Float',
        boolean: 'bool',
        datetime: '::ActiveSupport::TimeWithZone',
        date: '::Date',
        decimal: '::BigDecimal'
      }.freeze

      NESTED_SCOPES = [Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode].freeze

      def call(analysis, project)
        return [] unless analysis.source.include?('attr_json')

        analysis.prism_namespaces.filter_map do |namespace|
          calls = attr_json_calls(analysis, namespace)
          next if calls.empty?

          members = accessors(calls, project.inline_members_at(namespace.segments))
          Contribution.new(segments: namespace.segments, members:) unless members.empty?
        end
      end

      private

      # Only AttrJson::Record (through ActiveModel attributes) defines `flag?`.
      def accessors(calls, declared)
        defined = Passes.instance_def_names(declared)
        predicate = !MixinInference.included?(declared, 'AttrJson::Model')

        calls.flat_map { |call, inherited| accessor_members(call, inherited:, predicate:) }.reject { |member| defined.include?(member.name) }
      end

      def attr_json_calls(analysis, namespace)
        calls = []
        analysis.body_statements(namespace.node).each { |statement| collect_attr_json_calls(statement, {}, nil, calls) }
        calls
      end

      def collect_attr_json_calls(node, inherited, block_param, calls)
        return if NESTED_SCOPES.any? { |klass| node.is_a?(klass) }

        if with_options_call?(node)
          merged = inherited.merge(keyword_options(node.arguments&.arguments || []))
          param = first_block_param(node.block)
          collect_attr_json_calls(node.block.body, merged, param, calls) if node.block.body
          return
        end

        calls << [node, inherited] if attr_json_call?(node, block_param)
        node.compact_child_nodes.each { |child| collect_attr_json_calls(child, inherited, block_param, calls) }
      end

      def with_options_call?(node)
        node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == :with_options && node.block.is_a?(Prism::BlockNode)
      end

      def attr_json_call?(node, block_param)
        return false unless node.is_a?(Prism::CallNode) && node.name == :attr_json

        node.receiver.nil? || (block_param && node.receiver.is_a?(Prism::LocalVariableReadNode) && node.receiver.name == block_param)
      end

      def first_block_param(block)
        params = block.parameters
        required = params.is_a?(Prism::BlockParametersNode) && params.parameters&.requireds&.first

        required.name if required.is_a?(Prism::RequiredParameterNode)
      end

      def accessor_members(call, inherited:, predicate:)
        arguments = call.arguments&.arguments || []
        name_node, type_node, *rest = arguments
        return [] unless name_node.is_a?(Prism::SymbolNode)

        reader, writer = accessor_types(type_node, inherited.merge(keyword_options(rest)))
        members = [
          accessor_def(name_node.unescaped, "() -> #{reader}"),
          accessor_def("#{name_node.unescaped}=", "(#{writer} value) -> #{writer}")
        ]

        members << accessor_def("#{name_node.unescaped}?", '() -> bool') if predicate && boolean?(type_node)
        members
      end

      def boolean?(type_node)
        type_node.is_a?(Prism::SymbolNode) && type_node.unescaped == 'boolean'
      end

      # attr_json defaults an array to [] unless default: nil or NO_DEFAULT_PROVIDED is given.
      def accessor_types(type_node, options)
        type = resolve_type(type_node)
        if options[:array]
          array_type = "::Array[#{type}]"
          defaulted = options.key?(:default) ? options[:default] : true
          return [defaulted ? array_type : "#{array_type}?", "#{array_type}?"]
        end

        return %w[untyped untyped] if type == 'untyped'

        [options[:default] ? type : "#{type}?", "#{type}?"]
      end

      def accessor_def(name, method_type)
        B.method_definition(
          name,
          kind: :instance,
          overloads: B.overloads([B.method_type(method_type)])
        )
      end

      def keyword_options(nodes)
        options = {}
        nodes.each do |node|
          next unless node.is_a?(Prism::KeywordHashNode)

          node.elements.each do |element|
            next unless element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode)

            case element.key.unescaped
            when 'default' then options[:default] = default_provided?(element.value)
            when 'array' then options[:array] = element.value.is_a?(Prism::TrueNode)
            end
          end
        end
        options
      end

      def default_provided?(value)
        return false if value.is_a?(Prism::NilNode)

        LiteralInference.constant_path_names(value)&.last != 'NO_DEFAULT_PROVIDED'
      end

      def resolve_type(type_node)
        case type_node
        when Prism::SymbolNode
          TYPES.fetch(type_node.unescaped.to_sym, 'untyped')
        when Prism::CallNode
          constant = type_node.receiver.is_a?(Prism::ConstantPathNode) || type_node.receiver.is_a?(Prism::ConstantReadNode)
          type_node.name == :to_type && constant ? type_node.receiver.slice : 'untyped'
        else
          'untyped'
        end
      end
    end

    # Members and `self.new` of value classes built by `Data.define(...)` /
    # `Struct.new(...)`.
    class DataStructs
      def call(analysis, project)
        analysis.prism_namespaces.flat_map do |namespace|
          assigned = analysis.body_statements(namespace.node).filter_map do |statement|
            kind = ValueClasses.assignment_kind(statement) or next

            segments = namespace.segments + [SourceAnalysis::Segment.new(name: statement.name.to_s, kind: :class)]
            contribution(
              analysis,
              project,
              segments,
              statement.value,
              super_class: ValueClasses::SUPERCLASSES.fetch(kind)
            )
          end
          [*assigned, inherited_contribution(analysis, project, namespace)].compact
        end
      end

      private

      def inherited_contribution(analysis, project, namespace)
        node = namespace.node
        return unless node.is_a?(Prism::ClassNode) && ValueClasses.kind(node.superclass)

        contribution(analysis, project, namespace.segments, node.superclass, super_class: nil)
      end

      def contribution(analysis, project, segments, expression, super_class:)
        call = LiteralInference.unwrap_freeze(expression)
        scope = segments[0...-1].map(&:name)
        members = value_class_members(
          analysis,
          call,
          ValueClasses.kind(call),
          scope,
          project.inline_members_at(segments)
        )

        Contribution.new(segments:, members:, super_class:)
      end

      def value_class_members(analysis, call, kind, scope, declared)
        method_type = initialize_method_type(declared)
        defined = Passes.instance_def_names(declared)
        names = member_names(analysis, call, scope).reject { |name| defined.include?(name.to_sym) }

        members = attribute_members(names, kind, initialize_keyword_types(method_type))
        members << B.method_definition(:new, kind: :singleton, overloads: constructor_overloads(method_type)) unless singleton_new?(declared)
        members
      end

      def attribute_members(names, kind, keyword_types)
        names.map do |name|
          type = keyword_types.fetch(name.to_sym, 'untyped')
          kind == :data ? B.attr_reader(name, type) : B.attr_accessor(name, type)
        end
      end

      def initialize_keyword_types(method_type)
        return {} unless method_type

        function = method_type.type
        function.required_keywords.merge(function.optional_keywords).transform_values(&:type)
      end

      def constructor_overloads(method_type)
        return B.overloads([B.method_type('(*untyped) -> instance'), B.method_type('(**untyped) -> instance')]) unless method_type

        instance = B.parse_type('instance')
        B.overloads([method_type.update(type: method_type.type.update(return_type: instance))])
      end

      # `(?) -> void` (UntypedFunction) carries no keyword types.
      def initialize_method_type(declared)
        definition = Passes.instance_defs(declared).find { |member| member.name == :initialize && !member.method_type.empty? }
        method_type = definition&.overloads&.first&.method_type

        method_type unless method_type.nil? || method_type.type.is_a?(RBS::Types::UntypedFunction)
      end

      def singleton_new?(declared)
        declared.any? { |member| member.is_a?(RBS::AST::Ruby::Members::DefMember) && member.singleton? && member.name == :new }
      end

      def member_names(analysis, call, scope)
        (call.arguments&.arguments || []).flat_map do |argument|
          case argument
          when Prism::SymbolNode then [argument.unescaped]
          when Prism::SplatNode then splatted_names(analysis, argument.expression, scope)
          else []
          end
        end
      end

      def splatted_names(analysis, expression, scope)
        type_name = LiteralInference.constant_type_name(expression) or return []

        names = [*type_name.namespace.path, type_name.name].map(&:to_s)
        value = analysis.constant_table.value_node_for(names, type_name.absolute? ? [] : scope) or return []

        value = LiteralInference.unwrap_freeze(value)
        return [] unless value.is_a?(Prism::ArrayNode) && value.elements.all?(Prism::SymbolNode)

        value.elements.map(&:unescaped)
      end
    end

    # Class-body `alias new old` and `alias_method :new, :old`.
    class Aliases
      def self.alias?(statement)
        statement.is_a?(Prism::AliasMethodNode) ||
          (statement.is_a?(Prism::CallNode) && statement.name == :alias_method && statement.receiver.nil?)
      end

      def call(analysis, project)
        analysis.prism_namespaces.filter_map do |namespace|
          members = aliases_in(analysis, namespace)
          next if members.empty?

          defined = Passes.instance_def_names(project.inline_members_at(namespace.segments))
          members = members.reject { |member| defined.include?(member.new_name) }
          Contribution.new(segments: namespace.segments, members:) unless members.empty?
        end
      end

      private

      def aliases_in(analysis, namespace)
        analysis.body_statements(namespace.node).filter_map do |statement|
          next unless Aliases.alias?(statement) && !analysis.skipped?(statement)

          alias_member(statement)
        end
      end

      def alias_member(statement)
        new_name, old_name = statement.is_a?(Prism::AliasMethodNode) ? [statement.new_name, statement.old_name] : statement.arguments&.arguments
        return unless new_name.is_a?(Prism::SymbolNode) && old_name.is_a?(Prism::SymbolNode)

        B.alias_member(new_name.unescaped, old_name.unescaped)
      end
    end

    def self.enabled(projections = Settings::Projections.default)
      passes = registry.filter_map { |key, pass| pass if projections.public_send(key) }
      passes << Macros.new(projections.macros) if projections.macros.any?
      passes
    end

    def self.registry
      @registry ||= {
        attr_json: AttrJson.new,
        data_structs: DataStructs.new,
        aliases: Aliases.new,
        action_mailer: ActionMailer.new,
        current_attributes: CurrentAttributes.new
      }.freeze
    end
    private_class_method :registry
  end
end

require_relative 'passes/action_mailer'
require_relative 'passes/current_attributes'
require_relative 'passes/macros'
