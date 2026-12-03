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
      Prism::SymbolNode => '::Symbol',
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
      scalar_type(node) || composite_type(node)
    end

    def scalar_type(node)
      SCALARS[node.class]
    end

    def composite_type(node)
      case node
      when Prism::ArrayNode then array_type(node)
      when Prism::HashNode then hash_type(node)
      when Prism::RangeNode then range_type(node)
      when Prism::ParenthesesNode then parenthesized(node)
      when Prism::ConstantReadNode, Prism::ConstantPathNode then constant_reference(node)
      when Prism::CallNode then infer(node.receiver) if node.name == :freeze && node.receiver
      end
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
      element = union(node.elements)
      "::Array[#{element}]" if element
    end

    def hash_type(node)
      return if node.elements.empty? || !node.elements.all?(Prism::AssocNode)

      record_type(node) || generic_hash_type(node)
    end

    def record_type(node)
      return unless node.elements.all? { |assoc| record_key?(assoc.key) }

      # Duplicate keys collapse last-wins, matching Ruby hash semantics.
      fields = node.elements.to_h { |assoc| [assoc.key.unescaped, infer(assoc.value) || 'untyped'] }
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
      return if types.any?(nil)

      types = types.uniq
      return optional(types) if types.include?('nil')
      return if types.size > MAX_UNION

      types.join(' | ')
    end

    # Via RBS, so a proc/union operand is parenthesized: `(^() -> String)?`.
    def optional(types)
      rest = types - ['nil']
      RBS::Types::Optional.new(type: RBS::Parser.parse_type(rest.first, require_eof: true), location: nil).to_s if rest.size == 1
    end
  end
end
