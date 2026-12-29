require 'prism'
require_relative 'call_references'
require_relative 'records'
require_relative 'singleton_references'

module SteepKit
  module Boundaries
    # Walks one parsed file, recording the constants it defines and the constant/file references it mentions.
    class Walker < Prism::Visitor
      include CallReferences
      include SingletonReferences

      EMPTY_SCOPES = [].freeze

      attr_reader :definitions, :references, :requires

      def self.record_known(known, fqn)
        return unless fqn.include?('::')

        parts = fqn.split('::')
        (2..parts.size).each { |size| known.add(parts.first(size).join('::')) }
      end

      def initialize(known:, associations:, line_offset: 0)
        super()
        @known = known
        @associations = associations
        @line_offset = line_offset
        @definitions = []
        @references = []
        @requires = []
        @scopes = []
        @anchored = []
        @scope_ranges = []
        @defined = Set.new
        @option_frames = []
        @lexical = EMPTY_SCOPES
        @excluded_fqn = nil
        @deferred = false
      end

      def deferred?
        @deferred
      end

      def attach_rbs(rbs_refs)
        rbs_refs.each do |ref|
          scopes = scope_at(ref[:line], ref[:offset])

          @references << NameReference.new(
            {
              kind: :rbs,
              names: ref[:names],
              absolute: ref[:absolute],
              scopes:,
              line: ref[:line],
              api_signature: ref[:api_signature]
            }
          )
        end
      end

      def visit_class_node(node)
        segments, absolute = path_of(node.constant_path)

        unless segments
          node.superclass&.accept(self)
          node.constant_path.accept(self)
          return node.body&.accept(self)
        end

        kind = node.superclass ? :subclass : :class
        fqn, anchored = define(segments, absolute, node.constant_path, kind, shell: shell?(node))

        with_excluded(fqn) { node.superclass.accept(self) } if node.superclass
        enter_scope(fqn, anchored, node, node.superclass || node.constant_path)
      end

      def visit_module_node(node)
        segments, absolute = path_of(node.constant_path)

        unless segments
          node.constant_path.accept(self)
          return node.body&.accept(self)
        end

        fqn, anchored = define(segments, absolute, node.constant_path, :module, shell: shell?(node))
        enter_scope(fqn, anchored, node, node.constant_path)
      end

      def visit_singleton_class_node(node)
        visit_reopened(node.expression)
        enter_scope("#<Class:#{@scopes.last || 'Object'}>", false, node, node.expression)
      end

      def visit_constant_read_node(node)
        reference(:constant, [node.name.to_s], false, node)
      end

      def visit_constant_path_node(node)
        segments, absolute = path_of(node)
        return visit_root(node) unless segments

        reference(:constant, segments, absolute, node)
      end

      def visit_constant_write_node(node)
        fqn, _, fresh = define([node.name.to_s], false, node, :constant)
        fresh ? with_excluded(fqn) { node.value.accept(self) } : node.value.accept(self)
      end
      alias visit_constant_or_write_node visit_constant_write_node

      def visit_constant_and_write_node(node)
        define([node.name.to_s], false, node, :constant_update)
        node.value.accept(self)
      end
      alias visit_constant_operator_write_node visit_constant_and_write_node

      def visit_constant_path_write_node(node)
        fqn, fresh = define_path(node.target, :constant)
        fresh ? with_excluded(fqn) { node.value.accept(self) } : node.value.accept(self)
      end
      alias visit_constant_path_or_write_node visit_constant_path_write_node

      def visit_constant_path_and_write_node(node)
        define_path(node.target, :constant_update)
        node.value.accept(self)
      end
      alias visit_constant_path_operator_write_node visit_constant_path_and_write_node

      def visit_constant_target_node(node)
        define([node.name.to_s], false, node, :constant)
      end

      def visit_constant_path_target_node(node)
        define_path(node, :constant)
      end

      private

      def enter_scope(fqn, anchored, node, header)
        push_scope(fqn, anchored)
        record_scope_range(node, header)
        node.body&.accept(self)
        pop_scope
      end

      def record_scope_range(node, header)
        @scope_ranges << {
          header_end_line: header.location.end_line - @line_offset,
          body_start: node.body&.location&.start_offset,
          end_offset: node.end_keyword_loc.start_offset,
          lexical: @lexical
        }
      end

      def scope_at(line, offset)
        match = @scope_ranges.reverse_each.find do |range|
          offset < range[:end_offset] && (line > range[:header_end_line] || (range[:body_start] && offset >= range[:body_start]))
        end

        match ? match[:lexical] : EMPTY_SCOPES
      end

      def define_path(target, kind)
        segments, absolute = path_of(target)

        if segments
          fqn, _, fresh = define(segments, absolute, target, kind)
          return [fqn, fresh]
        end

        visit_root(target)
        [nil, false]
      end

      def shell?(node)
        body = node.body
        return false unless body.is_a?(Prism::StatementsNode)

        body.body.all? { |statement| statement.is_a?(Prism::ClassNode) || statement.is_a?(Prism::ModuleNode) }
      end

      def define(segments, absolute, node, kind, shell: false)
        segments, absolute = normalize(segments, absolute)
        fqn, anchored = qualify(segments, absolute)
        fresh = !@defined.include?(fqn)

        @defined.add(fqn)
        @definitions << Definition.new(
          fqn:,
          line: line_of(node),
          written: segments.size,
          kind:,
          shell:
        )
        record_known(fqn) if anchored

        [fqn, anchored, fresh]
      end

      # [fqn, anchored]: anchored when the name does not depend on a name this file has not seen yet.
      def qualify(segments, absolute)
        path = segments.join('::')
        return [path, true] if absolute || @scopes.empty?
        return ["#{@scopes.last}::#{path}", @anchored.last] if segments.one?

        @deferred = true

        index = @scopes.rindex { |candidate| @known.include?("#{candidate}::#{segments.first}") }
        index ? ["#{@scopes[index]}::#{path}", @anchored[index]] : [path, false]
      end

      def record_known(fqn)
        Walker.record_known(@known, fqn)
      end

      def reference(kind, segments, absolute, node)
        segments, absolute = normalize(segments, absolute)

        @references << NameReference.new(
          {
            kind:,
            names: segments.freeze,
            absolute:,
            scopes: @lexical,
            line: line_of(node),
            exclude: @excluded_fqn
          }
        )
      end

      def with_excluded(fqn)
        previous = @excluded_fqn

        @excluded_fqn = fqn

        yield
      ensure
        @excluded_fqn = previous
      end

      def normalize(segments, absolute)
        skip = 0
        skip += 1 while segments[skip] == 'Object' && skip < segments.size - 1

        skip.zero? ? [segments, absolute] : [segments.drop(skip), true]
      end

      # [segments, absolute] for a path made only of constants, nil when a part is dynamic.
      def path_of(node)
        segments = []

        while node.is_a?(Prism::ConstantPathNode) || node.is_a?(Prism::ConstantPathTargetNode)
          segments.unshift(node.name.to_s)
          node = node.parent
        end

        return [segments, true] if node.nil?

        [[node.name.to_s, *segments], false] if node.is_a?(Prism::ConstantReadNode)
      end

      def visit_root(node)
        node = node.parent while node.is_a?(Prism::ConstantPathNode) || node.is_a?(Prism::ConstantPathTargetNode)
        node&.accept(self)
      end

      def push_scope(fqn, anchored)
        @scopes.push(fqn)
        @anchored.push(anchored)
        @lexical = @scopes.reverse.freeze
      end

      def pop_scope
        @scopes.pop
        @anchored.pop
        @lexical = @scopes.reverse.freeze
      end

      def line_of(node)
        node.location.start_line - @line_offset
      end
    end
  end
end
