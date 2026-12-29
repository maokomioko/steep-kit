require 'prism'
require 'rbs'
require_relative 'literal_inference'

module SteepKit
  # Types every constant assignment in one file: literal inference for
  # pure-literal values, trailing `#:` annotations as seeds, and references
  # to sibling constants resolved lexically (innermost namespace outward),
  # iterated to a fixed point so chains work and cycles stay untyped.
  class ConstantTable
    # scope: enclosing names, compact paths split (`class A::B` -> A, B);
    # nesting: headers as written (`A::B`), which rubydex resolves from.
    class Entry
      attr_reader :qualified_name, :value_node, :scope, :nesting

      def initialize(qualified_name:, value_node:, scope:, nesting:)
        @qualified_name = qualified_name
        @value_node = value_node
        @scope = scope
        @nesting = nesting
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [qualified_name, value_node, scope, nesting] == [other.qualified_name, other.value_node, other.scope, other.nesting]
      end
      alias eql? ==

      def hash
        [self.class, qualified_name, value_node, scope, nesting].hash
      end
    end

    ANNOTATION = /\A#:\s+(?<type>.+)/

    def initialize(prism_result)
      @entries = {}
      @entries_by_name = {}
      @types = {}
      @types_by_name = {}
      collect(prism_result.value, [], [])
      seed_annotations(prism_result)
      resolve!
    end

    def type_at(node)
      @types[node.location.start_offset]
    end

    def entry_at(node)
      @entries[node.location.start_offset]
    end

    # The value assigned to `names` as seen from `scope`, innermost namespace
    # outward — the walk Ruby takes for a constant reference — or nil.
    def value_node_for(names, scope)
      lookup(names, scope) { |qualified| @entries_by_name[qualified]&.value_node }
    end

    private

    def collect(node, scope, nesting)
      case node
      when Prism::ModuleNode, Prism::ClassNode
        path = qualify(node.constant_path, scope)
        if path
          collect_children(node.body, path, nesting + [node.constant_path.slice])
        else
          collect_children(node.body, scope, nesting)
        end
      when Prism::ProgramNode
        collect_children(node.statements, scope, nesting)
      when Prism::ConstantWriteNode, Prism::ConstantPathWriteNode
        path = qualify(node, scope)
        record(node, path, scope, nesting) if path
      end
    end

    def collect_children(body, scope, nesting)
      statements = body.is_a?(Prism::StatementsNode) ? body.body : []
      statements.each { |child| collect(child, scope, nesting) }
    end

    def qualify(node, scope)
      type_name = LiteralInference.constant_type_name(node) or return

      names = [*type_name.namespace.path, type_name.name].map(&:to_s)
      type_name.absolute? ? names : scope + names
    end

    # Ruby evaluates the value in the enclosing scope, even for an absolute name.
    def record(node, path, scope, nesting)
      entry = Entry.new(
        qualified_name: "::#{path.join('::')}",
        value_node: node.value,
        scope:,
        nesting:
      )

      @entries[node.location.start_offset] = entry
      @entries_by_name[entry.qualified_name] = entry
    end

    # Trailing `#: Type` annotations type their assignment even when the
    # value is computed, so references to annotated constants resolve.
    # Skips invalid bytes: Steep must not fail where upstream does not.
    def seed_annotations(prism_result)
      annotations = prism_result.comments.filter_map do |comment|
        text = comment.slice
        match = text.valid_encoding? && text.strip.match(ANNOTATION)
        [comment.location.start_line, match[:type]] if match
      end.to_h

      @entries.each do |offset, entry|
        type = seed_type(annotations[entry.value_node.location.end_line], entry)
        store(offset, entry, type) if type
      end
    end

    # Inside a namespace only absolute names: the type reaches referencing
    # constants unresolved, where a relative name would read from the root.
    def seed_type(text, entry)
      type = text && RBS::Parser.parse_type(text, require_eof: true) or return
      type.to_s unless entry.scope.any? && relative_names?(type)
    rescue RBS::ParsingError, ArgumentError, EncodingError
      nil
    end

    def relative_names?(type)
      names = []
      type.map_type_name do |name, *|
        names << name
        name
      end
      names.any? { |name| !name.absolute? }
    end

    def resolve!
      loop do
        progressed = false
        @entries.each do |offset, entry|
          next if @types.key?(offset)

          inference = LiteralInference.new(resolver: resolver_for(entry.scope))
          type = inference.type_for(entry.value_node)
          next unless type

          store(offset, entry, type)
          progressed = true
        end
        break unless progressed
      end
    end

    def store(offset, entry, type)
      @types[offset] = type
      @types_by_name[entry.qualified_name] = type
    end

    def resolver_for(scope)
      ->(names, absolute:) do
        next @types_by_name["::#{names.join('::')}"] if absolute

        lookup(names, scope) { |qualified| @types_by_name[qualified] }
      end
    end

    # Yields the qualified candidates for `names` from `scope` outward; the
    # first truthy block result wins.
    def lookup(names, scope)
      scope.size.downto(0) do |depth|
        hit = yield "::#{(scope.first(depth) + names).join('::')}"
        return hit if hit
      end
      nil
    end
  end
end
