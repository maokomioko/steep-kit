require_relative 'statement_groups'

module RuboCop
  module Cop
    module Core
      class GuardClauseSpacing < Base
        extend AutoCorrector
        include StatementGroups

        MSG = 'Set a guard clause apart from the statement before it with a blank line.'.freeze

        def on_def(node)
          body = statements(node.body)
          return unless body&.begin_type?
          return if two_one_line_statements?(body)

          body.children.each_cons(2) do |previous, statement|
            next unless opens_guards?(previous, statement)

            blank_line_after(previous, statement, MSG)
          end
        end
        alias on_defs on_def

        private

        def opens_guards?(previous, statement)
          return false unless guard?(statement)
          return false if guard?(previous) || without_modifier(previous).assignment?

          !blank_between?(previous, statement)
        end
      end
    end
  end
end
