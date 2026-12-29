require_relative 'statement_groups'

module RuboCop
  module Cop
    module Core
      class StepSpacing < Base
        extend AutoCorrector
        include StatementGroups

        MSG = 'Set a statement that does not use the assignment above it apart with a blank line.'.freeze

        def on_def(node)
          body = statements(node.body)
          return unless body&.begin_type?

          steps(body).each { |step| check_step(step) }
        end
        alias on_defs on_def

        private

        def steps(body)
          body.children.slice_when { |earlier, later| blank_between?(earlier, later) || opens_step?(earlier, later) }
        end

        def opens_step?(earlier, later)
          local_assignment?(later) && !local_assignment?(earlier)
        end

        def check_step(step)
          names = assigned_names(step)
          return if names.empty?

          step.each_cons(2) do |previous, statement|
            next if local_assignment?(previous) || guard?(statement) || uses?(statement, names)

            return blank_line_after(previous, statement, MSG)
          end
        end

        def assigned_names(step)
          step.select { |statement| local_assignment?(statement) }.flat_map { |assignment| targets(assignment) }.map(&:name)
        end

        def uses?(statement, names)
          statement.each_node(:lvar, :lvasgn).any? { |local| names.include?(local.name) }
        end
      end
    end
  end
end
