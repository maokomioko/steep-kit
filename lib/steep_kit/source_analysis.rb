require 'prism'
require 'rbs'
require_relative 'alias_skip'
require_relative 'constant_literal_inference'
require_relative 'constant_table'
require_relative 'dynamic_superclasses'
require_relative 'error'
require_relative 'literal_inference'
require_relative 'paths'
require_relative 'value_classes'

module SteepKit
  # Shared per-file parse for projection passes: the native RBS inline view
  # plus the raw Prism AST for constructs the inline parser does not model.
  class SourceAnalysis
    class Segment
      attr_reader :name, :kind

      def initialize(name:, kind:)
        @name = name
        @kind = kind
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && name == other.name && kind == other.kind
      end
      alias eql? ==

      def hash
        [name, kind].hash
      end
    end

    class InlineNamespace
      attr_reader :segments, :decl

      def initialize(segments:, decl:)
        @segments = segments
        @decl = decl
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && segments == other.segments && decl == other.decl
      end
      alias eql? ==

      def hash
        [self.class, segments, decl].hash
      end
    end

    class PrismNamespace
      attr_reader :segments, :node

      def initialize(segments:, node:)
        @segments = segments
        @node = node
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && segments == other.segments && node == other.node
      end
      alias eql? ==

      def hash
        [self.class, segments, node].hash
      end
    end

    # Diagnostics the generators tolerate (lint still reports them all): the
    # parser drops the construct and the signature is merely incomplete.
    IGNORABLE_INLINE_DIAGNOSTICS = [
      RBS::InlineParser::Diagnostic::NotImplementedYet,
      RBS::InlineParser::Diagnostic::UnusedInlineAnnotation,
      RBS::InlineParser::Diagnostic::NonConstantModuleName,
      RBS::InlineParser::Diagnostic::NonConstantClassName,
      RBS::InlineParser::Diagnostic::NonConstantSuperClassName
    ].freeze

    SKIPPABLE = [Prism::ClassNode, Prism::ModuleNode, Prism::DefNode, Prism::ConstantWriteNode, Prism::ConstantPathWriteNode].freeze
    CLOSED = [Prism::DefNode, Prism::ConstantWriteNode, Prism::ConstantPathWriteNode].freeze
    DECLARING_CALLS = %i[include extend prepend attr_reader attr_writer attr_accessor].freeze

    attr_reader :path

    # Depth-first walk over a Prism subtree, the node itself included.
    def self.each_node(node, prune: [], &block)
      return if prune.any? { |klass| node.is_a?(klass) }

      yield node
      node.compact_child_nodes.each { |child| each_node(child, prune:, &block) }
    end

    def self.qualified_name(segments)
      segments.map(&:name).join('::')
    end

    def initialize(root:, path:)
      @root = Pathname(root).expand_path
      @path = Pathname(path).cleanpath.to_s
    end

    def source
      @source ||= File.read(absolute_path, encoding: 'UTF-8')
    end

    def prism
      @prism ||= Prism.parse(source).tap do |result|
        raise_parse_errors!(result) unless result.success?
        raise_invalid_comments!(result)
      end
    end

    def constant_table
      @constant_table ||= ConstantTable.new(prism)
    end

    # Raw native parse, diagnostics included — the lint reports these.
    def inline_result
      @inline_result ||= begin
        buffer = RBS::Buffer.new(name: @path, content: source)
        ConstantLiteralInference::TABLES[buffer] = constant_table
        RBS::InlineParser.parse(buffer, prism)
      end
    end

    # Validated view for generators: raises on any non-ignorable diagnostic.
    def inline
      @inline ||= inline_result.tap do |result|
        result.diagnostics.each do |diagnostic|
          next if ignorable_inline_diagnostic?(diagnostic)

          raise SourceError.new(@path, "inline RBS: #{diagnostic.message}")
        end
      end
    end

    def rbs_source
      result = inline
      RBS::Source::Ruby.new(
        result.buffer,
        result.prism_result,
        result.declarations,
        result.diagnostics
      )
    end

    # Flattened namespaces from the native inline parser, outer-first.
    def inline_namespaces
      @inline_namespaces ||= [].tap do |namespaces|
        inline.declarations.each { |declaration| walk_inline(declaration, [], namespaces) }
      end
    end

    def constant_decls
      @constant_decls ||= [*inline.declarations, *inline_namespaces.flat_map { |namespace| namespace.decl.members }]
        .grep(RBS::AST::Ruby::Declarations::ConstantDecl)
        .sort_by { |declaration| declaration.node.location.start_offset }
    end

    # Flattened namespaces from the Prism AST, outer-first.
    # `# @rbs skip` drops a subtree, matching the native parser.
    def prism_namespaces
      walk_prism_once
      @prism_namespaces
    end

    # Skipped namespaces included (a skip hides members, not the kind), plus value classes.
    def declared_kinds
      walk_prism_once
      @declared_kinds
    end

    # `# @rbs skip` in the leading comment block of a Prism node.
    def skipped?(node)
      return false unless source.include?('skip')

      block = comment_association.leading_block(node)&.block
      block ? block.each_paragraph([]).any?(RBS::AST::Ruby::Annotations::SkipAnnotation) : false
    end

    # Depth-first over the Prism nodes the native inline parser visits.
    def each_parsed_node(node = prism.value, &block)
      return if SKIPPABLE.any? { |klass| node.is_a?(klass) } && skipped?(node)

      yield node

      return if CLOSED.any? { |klass| node.is_a?(klass) }
      return if node.is_a?(Prism::CallNode) && (node.receiver || DECLARING_CALLS.include?(node.name))

      node.compact_child_nodes.each { |child| each_parsed_node(child, &block) }
    end

    def body_statements(node)
      ValueClasses.statements(node)
    end

    private

    def comment_association
      @comment_association ||= RBS::InlineParser::CommentAssociation.build(RBS::Buffer.new(name: @path, content: source), prism)
    end

    def walk_inline(declaration, parent_segments, namespaces)
      case declaration
      when RBS::AST::Ruby::Declarations::ClassDecl
        segments = nested_segments(parent_segments, declaration.class_name, :class)
      when RBS::AST::Ruby::Declarations::ModuleDecl
        segments = nested_segments(parent_segments, declaration.module_name, :module)
      else
        return
      end

      namespaces << InlineNamespace.new(segments:, decl: declaration)
      declaration.members.each { |member| walk_inline(member, segments, namespaces) }
    end

    def nested_segments(parent_segments, type_name, kind)
      *parents, leaf = [*type_name.namespace.path, type_name.name].map(&:to_s)

      segments = parents.map { |name| Segment.new(name:, kind: nil) } + [Segment.new(name: leaf, kind:)]
      type_name.absolute? ? segments : parent_segments + segments
    end

    def walk_prism_once
      return if @prism_namespaces

      @walked_namespaces = []
      @walked_kinds = []
      walk_prism(prism.value, [], skipped: false)
      @declared_kinds = @walked_kinds
      @prism_namespaces = @walked_namespaces
    end

    def walk_prism(node, parent_segments, skipped:)
      case node
      when Prism::ClassNode, Prism::ModuleNode then walk_namespace(node, parent_segments, skipped:)
      when Prism::ConstantWriteNode then record_value_class(node, parent_segments) unless skipped
      when Prism::ProgramNode
        body_statements(node).each { |child| walk_prism(child, parent_segments, skipped:) }
      end
    end

    def walk_namespace(node, parent_segments, skipped:)
      type_name = LiteralInference.constant_type_name(node.constant_path) or return

      segments = nested_segments(
        parent_segments,
        type_name,
        node.is_a?(Prism::ClassNode) ? :class : :module
      )
      skipped ||= skipped?(node)

      @walked_kinds << [SourceAnalysis.qualified_name(segments), segments.last.kind]
      @walked_namespaces << PrismNamespace.new(segments:, node:) unless skipped
      body_statements(node).each { |child| walk_prism(child, segments, skipped:) }
    end

    def record_value_class(node, parent_segments)
      return unless parent_segments.any? && ValueClasses.assignment_kind(node)

      @walked_kinds << ["#{SourceAnalysis.qualified_name(parent_segments)}::#{node.name}", :class]
    end

    def ignorable_inline_diagnostic?(diagnostic)
      IGNORABLE_INLINE_DIAGNOSTICS.any? { |diagnostic_class| diagnostic.is_a?(diagnostic_class) }
    end

    def absolute_path
      candidate = @root.join(@path).cleanpath
      raise SourceError.new(@path, 'source path escapes the project root') unless Paths.within?(candidate, @root)

      candidate
    end

    # RBS fails on a non-UTF-8 comment; non-UTF-8 literals are fine.
    def raise_invalid_comments!(result)
      comment = result.comments.find { |candidate| !candidate.slice.valid_encoding? } or return
      raise SourceError.new(@path, "comment on line #{comment.location.start_line} is not valid UTF-8")
    end

    def raise_parse_errors!(result)
      messages = result.errors.map { |error| "line #{error.location.start_line}: #{error.message}" }
      raise SourceError.new(@path, "parse error: #{messages.join('; ')}")
    end
  end
end
