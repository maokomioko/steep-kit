require 'rbs'
require 'stringio'

module SteepKit
  # Construction helpers for classic RBS declarations emitted into
  # sig/projected and in-memory mixin reopenings.
  module RbsBuilder
    extend self

    def type_name(name)
      name.is_a?(RBS::TypeName) ? name : RBS::TypeName.parse(name.to_s)
    end

    def method_definition(name, kind:, overloads:)
      RBS::AST::Members::MethodDefinition.new(
        name: name.to_sym,
        kind:,
        overloads:,
        annotations: [],
        location: nil,
        comment: nil,
        overloading: false,
        visibility: nil
      )
    end

    def overloads(method_types)
      method_types.map do |method_type|
        RBS::AST::Members::MethodDefinition::Overload.new(
          method_type: method_type.update(location: nil),
          annotations: []
        )
      end
    end

    def method_type(string)
      RBS::Parser.parse_method_type(string)
    end

    def alias_member(new_name, old_name)
      RBS::AST::Members::Alias.new(
        new_name: new_name.to_sym,
        old_name: old_name.to_sym,
        kind: :instance,
        annotations: [],
        location: nil,
        comment: nil
      )
    end

    def mixin(klass, name, args: [])
      klass.new(name: type_name(name), args:, annotations: [], location: nil, comment: nil)
    end

    def include_member(name)
      mixin(RBS::AST::Members::Include, name)
    end

    def extend_member(name)
      mixin(RBS::AST::Members::Extend, name)
    end

    def attr_reader(name, type)
      attribute(RBS::AST::Members::AttrReader, name, type)
    end

    def attr_accessor(name, type)
      attribute(RBS::AST::Members::AttrAccessor, name, type)
    end

    def attribute(klass, name, type)
      klass.new(
        name: name.to_sym,
        type: parse_type(type),
        ivar_name: nil,
        kind: :instance,
        annotations: [],
        location: nil,
        comment: nil,
        visibility: nil
      )
    end

    def parse_type(type)
      type.is_a?(String) ? RBS::Parser.parse_type(type) : type
    end

    def class_decl(name, members, super_class: nil, type_params: [])
      RBS::AST::Declarations::Class.new(
        name: type_name(name),
        type_params:,
        super_class: super_class.is_a?(String) ? parse_super_class(super_class) : super_class,
        members:,
        annotations: [],
        location: nil,
        comment: nil
      )
    end

    def parse_super_class(expression)
      type = RBS::Parser.parse_type(expression)
      superclass_ref(type.name, type.args)
    end

    def superclass_ref(name, args)
      RBS::AST::Declarations::Class::Super.new(name:, args:, location: nil)
    end

    def module_decl(name, members, type_params: [], self_types: [])
      RBS::AST::Declarations::Module.new(
        name: type_name(name),
        type_params:,
        self_types:,
        members:,
        annotations: [],
        location: nil,
        comment: nil
      )
    end

    def namespace_decl(name, kind, members, super_class: nil)
      kind == :class ? class_decl(name, members, super_class:) : module_decl(name, members)
    end

    # Wrap members in the enclosing namespace declarations, innermost last.
    # Compact paths stay compact: nesting would change how RBS resolves relative names.
    def nest(segments, members, super_class: nil)
      *parents, (leaf_name, leaf_kind) = segments.slice_after(&:kind).map { |run| [run.map(&:name).join('::'), run.last.kind] }
      parents.reverse.reduce(
        namespace_decl(
          leaf_name,
          leaf_kind,
          members,
          super_class:
        )
      ) do |declaration, (name, kind)|
        namespace_decl(name, kind, [declaration])
      end
    end

    # Classic RBS text for the declarations.
    def write(declarations)
      body = StringIO.new
      RBS::Writer.new(out: body).write(declarations)
      body.string
    end
  end
end
