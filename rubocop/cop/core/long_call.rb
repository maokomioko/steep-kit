module RuboCop
  module Cop
    module Core
      class LongCall < Base
        extend AutoCorrector

        MSG = 'A long call puts one argument per line, with the closing parenthesis on its own line.'.freeze
        BLOCKS = %i[block numblock itblock].freeze
        TEXT = %i[dstr dsym xstr regexp].freeze
        CONDITIONALS = %i[if while until while_post until_post].freeze

        def on_send(node)
          return if part_of_ignored_node?(node)
          return unless long?(node) && breakable?(node)

          ignore_node(node)
          add_offense(node.loc.selector) { |corrector| break_arguments(corrector, node) }
        end
        alias on_csend on_send

        private

        def long?(node)
          return false unless node.parenthesized? && node.loc.begin.line == node.loc.end.line

          elements(node).size >= min_arguments && line_of(node).length > max_line_length
        end

        def breakable?(node)
          return false if elements(node).any? { |element| heredoc?(element) }
          return false if node.each_ancestor(*TEXT).any?
          return false if node.each_ancestor(*BLOCKS).any?(&:single_line?)
          return false if node.each_ancestor(:rescue).any?(&:single_line?)

          node.each_ancestor(*CONDITIONALS).none? { |ancestor| same_line_branch?(ancestor) || condition_of?(ancestor, node) }
        end

        def same_line_branch?(conditional)
          conditional.modifier_form? || (conditional.if_type? && conditional.ternary?)
        end

        def condition_of?(conditional, node)
          condition = conditional.condition
          condition.equal?(node) || condition.each_descendant.any? { |descendant| descendant.equal?(node) }
        end

        def elements(node)
          node.arguments.flat_map { |argument| argument.hash_type? && !argument.braces? ? argument.children : [argument] }
        end

        def heredoc?(element)
          element.each_node(:str, :dstr, :xstr).any?(&:heredoc?)
        end

        def line_of(node)
          processed_source.lines[node.loc.begin.line - 1]
        end

        def break_arguments(corrector, node)
          outer = line_of(node)[/\A */]
          inner = "#{outer}  "

          corrector.insert_after(node.loc.begin, "\n#{inner}")
          elements(node).each_cons(2) { |left, right| corrector.replace(left.source_range.end.join(right.source_range.begin), ",\n#{inner}") }
          corrector.insert_before(node.loc.end, "\n#{outer}")
        end

        def max_line_length
          cop_config.fetch('MaxLineLength')
        end

        def min_arguments
          cop_config.fetch('MinArguments')
        end
      end
    end
  end
end
