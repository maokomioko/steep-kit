require_relative 'statement_groups'

module RuboCop
  module Cop
    module Core
      class LocalAssignmentSpacing < Base
        extend AutoCorrector
        include RangeHelp
        include StatementGroups

        MSG = 'Set local assignments apart from the statement that follows them with a blank line.'.freeze
        BEFORE_MSG = 'Set local assignments apart from the statement before them with a blank line.'.freeze
        GUARDED_MSG = 'Set the assignment a guard clause checks apart from the assignments before it with a blank line.'.freeze
        REASSIGNED_MSG = 'Set the assignment the next line reassigns apart from the assignments before it with a blank line.'.freeze
        RENDERED_MSG = 'Set the assignment the final render uses apart from the assignments before it with a blank line.'.freeze
        RENDER_MSG = 'Keep the final render right under the assignment it uses, without a blank line.'.freeze

        def on_def(node)
          body = statements(node.body)
          return unless body&.begin_type?
          return if two_one_line_statements?(body)

          rendered = rendered_assignment(*body.children.last(2))

          check_render(rendered, body.children.last) if rendered
          runs(body).each_cons(2) { |run, (statement, *)| check_boundary(run, statement) unless run.last.equal?(rendered) }
          runs(body).each { |run| separate_reassigned(run) }
        end
        alias on_defs on_def

        private

        def rendered_assignment(assignment, render)
          return unless render?(render) && local_assignment?(assignment) && one_line?(assignment)

          assignment if uses?(render, [assignment]) && !reassigns_previous?(assignment)
        end

        def render?(statement)
          call_to?(statement, render_methods) && one_line?(statement)
        end

        def render_methods
          cop_config.fetch('RenderMethods', [])
        end

        def check_render(assignment, render)
          previous = assignment.left_sibling

          blank_line_after(previous, assignment, RENDERED_MSG) if previous && adjacent_assignments?(previous, assignment)
          join(assignment, render) if only_blank_lines_between?(assignment, render)
        end

        def join(assignment, render)
          add_offense(render, message: RENDER_MSG) do |corrector|
            corrector.remove(range_between(line_start(assignment.last_line + 1), line_start(render.first_line)))
          end
        end

        def check_boundary(run, statement)
          return blank_line_after(run.last, statement, BEFORE_MSG) if opens_assignments?(run, statement)
          return blank_line_after(run[-2], run.last, GUARDED_MSG) if guarded_assignment?(run, statement)
          return unless needs_blank_line?(run, statement)

          blank_line_after(run.last, statement, MSG)
        end

        def opens_assignments?(run, statement)
          local_assignment?(statement) && !local_assignment?(without_modifier(run.last)) && !blank_between?(run.last, statement)
        end

        def separate_reassigned(run)
          run.each_cons(2).with_index do |(assignment, following), index|
            next if index.zero? || !reassigned?(assignment, following) || reassigned?(run[index - 1], assignment)

            blank_line_after(run[index - 1], assignment, REASSIGNED_MSG)
          end
        end

        def reassigns_previous?(assignment)
          previous = assignment.left_sibling
          previous && adjacent_assignments?(previous, assignment) && reassigned?(previous, assignment)
        end

        def reassigned?(assignment, following)
          names = assigned_names([assignment])
          assigned_names([following]).intersect?(names) && following.each_node(:lvar).any? { |local| names.include?(local.name) }
        end

        def guarded_assignment?(run, statement)
          return false unless run.size > 2 && guard?(statement) && !blank_between?(run.last, statement)

          checked = statement.condition.each_node(:lvar).map(&:name) & assigned_names(run)

          checked.any? && (checked - assigned_names([run.last])).empty?
        end

        def runs(body)
          body.children.chunk_while { |earlier, later| adjacent_assignments?(earlier, later) }
        end

        def adjacent_assignments?(earlier, later)
          local_assignment?(earlier) && local_assignment?(later) && !blank_between?(earlier, later)
        end

        def needs_blank_line?(run, statement)
          return false unless local_assignment?(run.last)
          return false if blank_between?(run.last, statement)
          return true unless uses?(statement, run)
          return false if guard?(statement)

          !single_one_line?(run)
        end

        def uses?(statement, run)
          names = assigned_names(run)
          statement.each_node(:lvar, :lvasgn).any? { |local| names.include?(local.name) }
        end

        def assigned_names(assignments)
          assignments.flat_map { |assignment| targets(assignment) }.map(&:name)
        end

        def single_one_line?(run)
          run.one? && one_line?(run.first)
        end

        def only_blank_lines_between?(previous, statement)
          lines = processed_source.lines[last_line(previous)...(statement.first_line - 1)]
          lines.any? && lines.all?(&:blank?)
        end

        def line_start(line)
          processed_source.buffer.line_range(line).begin_pos
        end
      end
    end
  end
end
