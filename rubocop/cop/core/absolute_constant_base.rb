module RuboCop
  module Cop
    module Core
      # Inside a nested namespace, a constant path whose first segment repeats the
      # outermost enclosing segment is resolved against the lexical parents before it
      # reaches the top level. It reads as absolute and behaves as absolute only for as
      # long as no intermediate namespace defines that name; spell it `::Foo` so it
      # cannot be captured later.
      #
      # Only the outermost segment is flagged. A `Module.nesting` entry owns the segment
      # directly below it, never the top one, so prefixing the top one can never change
      # what a path points at. Names owned by an inner entry resolve relatively on
      # purpose and are left alone -- there the fix is to drop the segment, not to
      # anchor it.
      #
      # Compact declarations are exempt: they put a single entry in `Module.nesting`,
      # so nothing can shadow the path.
      #
      # @example
      #   # bad -- Conversations is looked up in Queues first
      #   module Queues
      #     module Conversations
      #       class Mature
      #         def call = Queues::Reporting.flush
      #       end
      #     end
      #   end
      #
      #   # good
      #   module Queues
      #     module Conversations
      #       class Mature
      #         def call = ::Queues::Reporting.flush
      #       end
      #     end
      #   end
      class AbsoluteConstantBase < Base
        extend AutoCorrector

        MSG = 'Prefix `%<name>s` with `::` -- it repeats the outermost enclosing ' \
          'namespace segment, so it resolves through the lexical parents first.'.freeze

        def on_const(node)
          return unless node.namespace.nil? # only the first segment of a path
          return if declaration_identifier?(node)

          declarations = node.each_ancestor(:class, :module).to_a
          return if declarations.size < 2 # compact style cannot shadow
          return unless outermost_segments(declarations).include?(node.short_name)

          add_offense(node, message: format(MSG, name: node.short_name)) do |corrector|
            corrector.insert_before(node, '::')
          end
        end

        private

        def outermost_segments(declarations)
          path_segments(declarations.last.identifier)
        end

        def path_segments(const_node)
          return [] unless const_node.respond_to?(:const_type?) && const_node.const_type?

          path_segments(const_node.namespace).push(const_node.short_name)
        end

        # The `Foo::Bar` in `class Foo::Bar` names the declaration; it is not a reference.
        def declaration_identifier?(node)
          root = node
          root = root.parent while root.parent&.const_type?
          owner = root.parent

          owner&.type?(:class, :module) && owner.identifier.equal?(root)
        end
      end
    end
  end
end
