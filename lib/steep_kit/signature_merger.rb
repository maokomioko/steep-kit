require 'rbs'
require_relative 'rbs_builder'

module SteepKit
  # Merges projection passes into one declaration per namespace. Typed members
  # beat untyped definitions, otherwise the first wins. Absolute names reset
  # nesting to the root; relative paths keep their context.
  class SignatureMerger
    Namespace = Struct.new(
      :kind,
      :opened,
      :anchor,
      :super_class,
      :self_types,
      :type_params,
      :member_table,
      :children,
      keyword_init: true
    ) do
      def self.blank
        new(
          kind: nil,
          opened: false,
          anchor: nil,
          super_class: nil,
          self_types: {},
          type_params: [],
          member_table: {},
          children: {}
        )
      end
    end

    def initialize(kinds: {})
      @kinds = kinds
      @root = Namespace.blank
    end

    def absorb(declarations)
      declarations.each { |declaration| absorb_declaration([], declaration) }
    end

    # Namespaces nothing opens are declared on their own, empty, outer first.
    def declarations
      opened, unopened = all_namespaces.partition { |_, node| node.opened }
      @anchored = opened.group_by { |_, node| node.anchor }
      unopened.filter_map { |path, node| parent_declaration(path, node) } + render_scope([]) + @root.member_table.values.map(&:first)
    end

    private

    def absorb_declaration(context, declaration)
      return absorb_into(@root, declaration) unless namespace?(declaration)

      path = segments(context, declaration.name)
      node = dig(path)

      merge_namespace_attributes(node, declaration)
      node.anchor ||= declaration.name.namespace.absolute? ? [] : context if node.opened && opens?(declaration)
      declaration.members.each do |member|
        namespace?(member) ? absorb_declaration(path, member) : absorb_into(node, member)
      end
    end

    def namespace?(declaration)
      declaration.is_a?(RBS::AST::Declarations::Class) || declaration.is_a?(RBS::AST::Declarations::Module)
    end

    def absorb_into(node, member)
      store(node.member_table, member_key(member), member)
    end

    def merge_namespace_attributes(node, declaration)
      class_decl = declaration.is_a?(RBS::AST::Declarations::Class)
      node.kind = class_decl ? :class : node.kind || :module

      node.opened ||= opens?(declaration)
      node.type_params = declaration.type_params if node.type_params.empty? && declaration.type_params.any?
      return merge_super_class(node, declaration) if class_decl

      declaration.self_types.each { |self_type| node.self_types[self_type.to_s] ||= self_type }
    end

    def opens?(declaration)
      declaration.members.any? || declaration.type_params.any? ||
        (declaration.is_a?(RBS::AST::Declarations::Class) ? !declaration.super_class.nil? : declaration.self_types.any?)
    end

    # A superclass with explicit type args beats a bare one.
    def merge_super_class(node, declaration)
      super_class = declaration.super_class or return
      node.super_class = super_class if node.super_class.nil? || (node.super_class.args.empty? && super_class.args.any?)
    end

    def segments(context, type_name)
      path = type_name.namespace.path.map(&:to_s) + [type_name.name.to_s]
      type_name.namespace.absolute? ? path : context + path
    end

    def dig(path)
      path.reduce(@root) { |node, name| node.children[name] ||= Namespace.blank }
    end

    def store(table, key, member)
      current = table[key]
      typed = !untyped_def?(member)
      return if current && (current.last || !typed)

      table[key] = [member, typed]
    end

    def member_key(member)
      case member
      when RBS::AST::Members::MethodDefinition then [:def, member.kind, member.name]
      when RBS::AST::Members::Alias then [:def, member.kind, member.new_name]
      when RBS::AST::Members::AttrReader, RBS::AST::Members::AttrWriter, RBS::AST::Members::AttrAccessor
        [:attr, member.class.name, member.kind, member.name]
      when RBS::AST::Declarations::Constant then [:const, member.name]
      when RBS::AST::Members::Include, RBS::AST::Members::Extend, RBS::AST::Members::Prepend
        [:mixin, member.class.name, member.name.to_s]
      when RBS::AST::Members::InstanceVariable then [:ivar, member.name]
      else member
      end
    end

    def untyped_def?(member)
      return false unless member.is_a?(RBS::AST::Members::MethodDefinition)

      member.overloads.all? do |overload|
        function = overload.method_type.type
        next true if function.is_a?(RBS::Types::UntypedFunction)

        function.each_param.all? { |param| param.type.is_a?(RBS::Types::Bases::Any) } &&
          function.return_type.is_a?(RBS::Types::Bases::Any) && overload.method_type.block.nil?
      end
    end

    def all_namespaces(node = @root, path = [], namespaces = [])
      node.children.each do |name, child|
        namespaces << [path + [name], child]
        all_namespaces(child, path + [name], namespaces)
      end
      namespaces
    end

    def render_scope(scope)
      @anchored.fetch(scope, []).map do |path, node|
        render(
          path.drop(scope.size).join('::'),
          node,
          node.member_table.values.map(&:first) + render_scope(path)
        )
      end
    end

    def render(name, node, members)
      if node.kind == :class
        RbsBuilder.class_decl(
          name,
          members,
          super_class: node.super_class,
          type_params: node.type_params
        )
      else
        RbsBuilder.module_decl(
          name,
          members,
          type_params: node.type_params,
          self_types: node.self_types.values
        )
      end
    end

    def parent_declaration(path, node)
      qualified = path.join('::')
      kind = node.kind || @kinds[qualified] or return

      RbsBuilder.namespace_decl("::#{qualified}", kind, [])
    end
  end
end
