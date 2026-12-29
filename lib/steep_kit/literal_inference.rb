require 'prism'
require 'rbs'

module SteepKit
  # Conservative literal-to-RBS inference behind the ConstantDecl patch (via
  # ConstantTable): nil for computed, empty, or too-ambiguous values.
  # Symbol-keyed hashes become records so literal-key access stays non-nil
  # under implicitly-returns-nil; computed leaves degrade per-key to untyped.
  class LiteralInference
    MAX_UNION = 3

    RECORD_KEY = /\A[A-Za-z_][A-Za-z0-9_]*\z/

    SCALARS = {
      Prism::StringNode => '::String',
      Prism::InterpolatedStringNode => '::String',
      Prism::IntegerNode => '::Integer',
      Prism::FloatNode => '::Float',
      Prism::RationalNode => '::Rational',
      Prism::ImaginaryNode => '::Complex',
      Prism::SymbolNode => '::Symbol',
      Prism::RegularExpressionNode => '::Regexp',
      Prism::InterpolatedRegularExpressionNode => '::Regexp',
      Prism::TrueNode => 'bool',
      Prism::FalseNode => 'bool',
      Prism::NilNode => 'nil'
    }.freeze

    def self.unwrap_freeze(node)
      node.is_a?(Prism::CallNode) && node.name == :freeze && node.receiver ? node.receiver : node
    end

    # What Prism raises on a mid-edit path (`Foo::`): Prism 2 renamed Prism 1's error.
    MID_EDIT_PATH_ERRORS = %i[MissingNodesInConstantPathError ErrorRecoveryNodesInConstantPathError]
      .select { |name| Prism::ConstantPathNode.const_defined?(name, false) }
      .map { |name| Prism::ConstantPathNode.const_get(name, false) }
      .freeze

    # The helper raises on a mid-edit path (`Foo::`).
    def self.constant_type_name(node)
      RBS::AST::Ruby::Helpers::ConstantHelper.constant_as_type_name(node)
    rescue *MID_EDIT_PATH_ERRORS
      nil
    end

    # Names of a constant read/path/write node via RBS's own helper; nil for dynamic parts.
    def self.constant_path_names(node)
      type_name = constant_type_name(node) or return
      [*type_name.namespace.path, type_name.name].map(&:to_s)
    end

    # resolver: (Array[String] names, absolute: bool) -> String type or nil
    def initialize(resolver: nil)
      @resolver = resolver
    end

    def type_for(node)
      type = infer(node)
      return unless type

      type if RBS::Parser.parse_type(type, require_eof: true)
    rescue RBS::ParsingError
      nil
    end

    private

    def infer(node)
      SCALARS[node.class] || composite_type(node)
    end

    def composite_type(node)
      case node
      when Prism::ArrayNode then array_type(node)
      when Prism::HashNode then hash_type(node)
      when Prism::RangeNode then range_type(node)
      when Prism::ParenthesesNode then parenthesized(node)
      when Prism::ConstantReadNode, Prism::ConstantPathNode then constant_reference(node)
      when Prism::CallNode then call_type(node)
      end
    end

    def call_type(node)
      return unless node.receiver

      case node.name
      when :freeze then infer(node.receiver) if node.arguments.nil?
      when :[], :fetch then record_lookup_type(node)
      when :values_at, :slice, :except then record_keys_call_type(node)
      when :merge then record_merge_type(node)
      when :keys then '::Array[::Symbol]' if node.arguments.nil? && record_type_for(node.receiver)
      when :values then record_values_type(node) if node.arguments.nil?
      when :invert then invert_type(node) if node.arguments.nil?
      end
    end

    def record_lookup_type(node)
      record = record_type_for(node.receiver) or return

      args = node.arguments&.arguments || []
      field_type = lookup_record_field(record, node.name, args) or return

      return field_type.to_s if args.size == 1

      fallback = infer(args[1]) or return
      format_union([field_type.to_s, fallback])
    end

    def lookup_record_field(record, method_name, args)
      max_args = method_name == :fetch ? 2 : 1
      return unless args.first.is_a?(Prism::SymbolNode) && args.size <= max_args

      field_type, required = record.all_fields[args.first.unescaped.to_sym]
      field_type if field_type && (required || method_name == :fetch)
    end

    def record_keys_call_type(node)
      record = record_type_for(node.receiver) or return

      args = node.arguments&.arguments || []
      return if args.empty? || !args.all?(Prism::SymbolNode)

      keys = args.map { |arg| arg.unescaped.to_sym }
      return record_values_at(record, keys) if node.name == :values_at

      format_record(node.name == :slice ? record.fields.slice(*keys) : record.fields.except(*keys))
    end

    def record_values_at(record, keys)
      types = keys.map { |key| record.fields[key]&.to_s }
      element = format_union(types) unless types.any?(nil)

      "::Array[#{element}]" if element
    end

    def record_merge_type(node)
      record = record_type_for(node.receiver) or return

      args = node.arguments&.arguments || []
      return if args.empty?

      extras = args.map { |arg| extract_record_fields(arg) }
      format_record(extras.reduce(record.fields, :merge)) unless extras.any?(nil)
    end

    def extract_record_fields(node)
      return record_fields(node) if node.is_a?(Prism::HashNode) || node.is_a?(Prism::KeywordHashNode)

      record_type_for(node)&.fields
    end

    def record_values_type(node)
      record = record_type_for(node.receiver) or return

      element = record_values_union(record)
      "::Array[#{element}]" if element
    end

    def invert_type(node)
      case (parsed = parsed_receiver_type(node.receiver))
      when RBS::Types::Record
        value = record_values_union(parsed)
        "::Hash[#{value}, ::Symbol]" if value
      when RBS::Types::ClassInstance
        "::Hash[#{parsed.args[1]}, #{parsed.args[0]}]" if parsed.name.to_s == '::Hash' && parsed.args.size == 2
      end
    end

    def record_values_union(record)
      format_union(record.all_fields.values.map { |type, _| type.to_s })
    end

    def record_type_for(node)
      parsed = parsed_receiver_type(node)
      parsed if parsed.is_a?(RBS::Types::Record)
    end

    def parsed_receiver_type(node)
      raw = infer(node) or return
      RBS::Parser.parse_type(raw, require_eof: true)
    rescue RBS::ParsingError
      nil
    end

    # The leading `::` lands in `absolute?` instead of the names.
    def constant_reference(node)
      return unless @resolver

      type_name = LiteralInference.constant_type_name(node) or return
      @resolver.call([*type_name.namespace.path, type_name.name].map(&:to_s), absolute: type_name.absolute?)
    end

    def parenthesized(node)
      body = node.body
      infer(body.body.first) if body.is_a?(Prism::StatementsNode) && body.body.size == 1
    end

    def array_type(node)
      return if node.elements.empty?

      types = node.elements.flat_map { |element| array_element_types(element) }
      element = format_union(types) unless types.any?(nil)

      "::Array[#{element}]" if element
    end

    def array_element_types(node)
      return [infer(node)] unless node.is_a?(Prism::SplatNode)

      parsed = node.expression && parsed_receiver_type(node.expression)
      return [nil] unless parsed.is_a?(RBS::Types::ClassInstance) && parsed.name.to_s == '::Array' && parsed.args.size == 1

      unpack_union_types(parsed.args.first)
    end

    def unpack_union_types(type)
      case type
      when RBS::Types::Union then type.types.map(&:to_s)
      when RBS::Types::Optional then [type.type.to_s, 'nil']
      else [type.to_s]
      end
    end

    def hash_type(node)
      return if node.elements.empty?

      format_record(record_fields(node)) || (generic_hash_type(node) if node.elements.all?(Prism::AssocNode))
    end

    def record_fields(node)
      parts = node.elements.map { |element| record_element_fields(element) }
      parts.reduce({}, :merge) unless parts.any?(nil)
    end

    def record_element_fields(element)
      case element
      when Prism::AssocNode
        { element.key.unescaped.to_sym => infer(element.value) || 'untyped' } if record_key?(element.key)
      when Prism::AssocSplatNode
        element.value && record_type_for(element.value)&.fields
      end
    end

    def format_record(fields)
      return if fields.nil? || fields.empty? || !fields.keys.all? { |key| key.is_a?(Symbol) && key.to_s.match?(RECORD_KEY) }

      "{ #{fields.map { |key, value| "#{key}: #{value}" }.join(', ')} }"
    end

    def record_key?(key)
      key.is_a?(Prism::SymbolNode) && key.unescaped.match?(RECORD_KEY)
    end

    def generic_hash_type(node)
      keys = union(node.elements.map(&:key))
      values = union(node.elements.map(&:value))

      "::Hash[#{keys}, #{values}]" if keys && values
    end

    def range_type(node)
      types = [node.left, node.right].compact.map { |side| infer(side) }
      "::Range[#{types.first}]" if types.uniq.size == 1 && !types.first.nil?
    end

    def union(nodes)
      return if nodes.empty?

      types = nodes.map { |node| infer(node) }
      format_union(types) unless types.any?(nil)
    end

    def format_union(types)
      unique = types.uniq
      return if unique.empty?
      return optional(unique) if unique.include?('nil')
      return if unique.size > MAX_UNION

      unique.join(' | ')
    end

    # Via RBS, so a proc/union operand is parenthesized: `(^() -> String)?`.
    def optional(types)
      rest = types - ['nil']
      RBS::Types::Optional.new(type: RBS::Parser.parse_type(rest.first, require_eof: true), location: nil).to_s if rest.size == 1
    end
  end
end
