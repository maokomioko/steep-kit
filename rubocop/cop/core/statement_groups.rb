module RuboCop
  module Cop
    module Core
      module StatementGroups
        private

        def statements(body)
          body = body.children.first while body&.type?(:rescue, :ensure)
          body
        end

        def two_one_line_statements?(body)
          body.children.size == 2 && body.children.all? { |statement| one_line?(statement) }
        end

        def local_assignment?(statement)
          targets(statement).all?(&:lvasgn_type?)
        end

        def targets(statement)
          return statement.lhs.children if statement.masgn_type?
          return [statement.assignment_node] if statement.type?(:op_asgn, :or_asgn, :and_asgn)

          [statement]
        end

        def without_modifier(statement)
          return statement unless statement.type?(:if, :while, :until) && statement.modifier_form?

          statement.if_type? ? statement.if_branch : statement.body
        end

        def guard?(statement)
          statement.if_type? && [statement.if_branch, statement.else_branch].compact.any? { |branch| exit?(branch) }
        end

        def exit?(branch)
          branch.guard_clause? || call_to?(branch, guard_methods)
        end

        def call_to?(statement, methods)
          statement.send_type? && !statement.receiver && methods.include?(statement.method_name.to_s)
        end

        def guard_methods
          config.for_cop('Core/GuardClauseSpacing').fetch('GuardMethods', [])
        end

        def blank_line_after(previous, statement, message)
          add_offense(statement, message:) do |corrector|
            corrector.insert_after(processed_source.buffer.line_range(last_line(previous)), "\n")
          end
        end

        def blank_between?(previous, statement)
          processed_source.lines[last_line(previous)...(statement.first_line - 1)].any?(&:blank?)
        end

        def last_line(statement)
          heredoc_ends = heredocs(statement).map { |string| string.loc.heredoc_end.line }
          [statement.last_line, *heredoc_ends].max
        end

        def one_line?(statement)
          statement.single_line? && heredocs(statement).none?
        end

        def heredocs(statement)
          statement.each_node(:str, :dstr, :xstr).select(&:heredoc?)
        end
      end
    end
  end
end
