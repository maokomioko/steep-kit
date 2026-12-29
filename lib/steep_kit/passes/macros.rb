require 'prism'
require 'rbs'
require_relative '../source_analysis'

module SteepKit
  module Passes
    # Opt-in pass for user-configured declarative DSL macros in `projections.macros`.
    class Macros
      NESTED_SCOPES = [Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode].freeze

      def initialize(rules)
        @rules = rules
      end

      def call(analysis, project)
        return [] if @rules.empty?

        analysis.prism_namespaces.filter_map do |namespace|
          calls = macro_calls(analysis, namespace)
          next if calls.empty?

          members = build_members(calls, namespace, project.inline_members_at(namespace.segments))
          Contribution.new(segments: namespace.segments, members:) unless members.empty?
        end
      end

      private

      def macro_calls(analysis, namespace)
        calls = []
        analysis.body_statements(namespace.node).each do |statement|
          SourceAnalysis.each_node(statement, prune: NESTED_SCOPES) do |node|
            next unless node.is_a?(Prism::CallNode) && node.receiver.nil? && @rules.key?(node.name)
            next if analysis.skipped?(node)

            calls << node
          end
        end
        calls
      end

      def build_members(calls, namespace, declared)
        qualified = SourceAnalysis.qualified_name(namespace.segments)
        defined = defined_method_keys(declared)
        seen_macros = Set.new
        members = calls.flat_map { |call| members_for_call(call, qualified, seen_macros) }

        members.reject { |member| defined_conflict?(member, defined) }
      end

      def members_for_call(call, qualified, seen_macros)
        rule = @rules.fetch(call.name)
        rendered = []

        rendered.concat(parse_templates(rule.declarations, qualified:)) if seen_macros.add?(call.name)
        symbol_arguments(call).each do |name|
          rendered.concat(parse_templates(rule.per_symbol_arg, name:, qualified:))
        end
        rendered
      end

      def symbol_arguments(call)
        (call.arguments&.arguments || []).grep(Prism::SymbolNode).map(&:unescaped)
      end

      def parse_templates(templates, qualified:, name: nil)
        return [] if templates.empty?

        lines = templates.map do |template|
          expanded = template.gsub('{{class}}', qualified)
          name ? expanded.gsub('{{name}}', name) : expanded
        end
        _, _, declarations = RBS::Parser.parse_signature("class MacroHost\n  #{lines.join("\n  ")}\nend\n")

        declarations.first.members
      end

      def defined_method_keys(declared)
        declared.grep(RBS::AST::Ruby::Members::DefMember).to_set { |member| [member.kind, member.name] }
      end

      def defined_conflict?(member, defined)
        member.is_a?(RBS::AST::Members::MethodDefinition) && defined.include?([member.kind, member.name])
      end
    end
  end
end
