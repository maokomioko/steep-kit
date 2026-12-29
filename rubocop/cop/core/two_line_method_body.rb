module RuboCop
  module Cop
    module Core
      class TwoLineMethodBody < Base
        extend AutoCorrector
        include RangeHelp

        MSG = 'A method of two one-line statements keeps them together, without a blank line.'.freeze

        def on_def(node)
          body = node.body
          return unless body&.begin_type? && body.children.size == 2

          first, last = body.children
          return unless separable?(first, last)

          add_offense(last) do |corrector|
            buffer = processed_source.buffer
            corrector.remove(range_between(buffer.line_range(first.last_line + 1).begin_pos, buffer.line_range(last.first_line).begin_pos))
          end
        end
        alias on_defs on_def

        private

        def separable?(first, last)
          return false unless [first, last].all? { |statement| statement.single_line? && !heredoc?(statement) }
          return false if guard?(first) || [first, last].any? { |statement| kept_apart?(statement) }

          blank_between?(first, last)
        end

        def blank_between?(first, last)
          lines = processed_source.lines[first.last_line...(last.first_line - 1)]
          lines.any? && lines.all?(&:blank?)
        end

        def guard?(statement)
          statement.if_type? && [statement.if_branch, statement.else_branch].compact.any?(&:guard_clause?)
        end

        def kept_apart?(statement)
          statement.type?(
            :super,
            :zsuper,
            :ivasgn
          ) || (statement.type?(
            :or_asgn,
            :and_asgn,
            :op_asgn
          ) && statement.children.first.ivasgn_type?)
        end

        def heredoc?(statement)
          statement.each_node(:str, :dstr, :xstr).any?(&:heredoc?)
        end
      end
    end
  end
end
