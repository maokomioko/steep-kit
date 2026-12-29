require 'rbs'
require_relative 'conventions'
require_relative 'error'
require_relative 'literal_inference'
require_relative 'passes'
require_relative 'source_analysis'
require_relative 'value_classes'

module SteepKit
  # Native inline-RBS diagnostics over the shared analyses, plus rules for
  # inline parser pitfalls and opt-in mixin alias target typing requirements.
  class LintInline
    SINGLETON_MEMBER_CALLS = %i[attr_reader attr_writer attr_accessor include extend prepend].freeze
    NESTED_SCOPES = [Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode].freeze

    def initialize(stdout: $stdout, stderr: $stderr)
      @stdout = stdout
      @stderr = stderr
    end

    def run(analyses)
      failures = analyses.flat_map { |analysis| lint_analysis(analysis) }
      report(failures)
      failures.empty? ? 0 : 1
    end

    private

    def lint_analysis(analysis)
      inline_diagnostics(analysis) + singleton_class_diagnostics(analysis) + value_class_block_diagnostics(analysis) +
        required_method_type_diagnostics(analysis)
    rescue SourceError => e
      [e.message]
    end

    def inline_diagnostics(analysis)
      analysis.inline_result.diagnostics.map do |diagnostic|
        kind = diagnostic.class.name.split('::').last
        "#{analysis.path}:#{diagnostic.location.start_line}: [#{kind}] #{diagnostic.message}"
      end
    end

    def singleton_class_diagnostics(analysis)
      return [] unless analysis.source.include?('<<')

      failures = []
      analysis.each_parsed_node do |node|
        next unless node.is_a?(Prism::SingletonClassNode) && node.expression.is_a?(Prism::SelfNode)

        each_singleton_member(analysis, node.body) { |member| failures << singleton_failure(analysis.path, member) }
      end
      failures.compact
    end

    def each_singleton_member(analysis, node, &block)
      case node
      when nil, *NESTED_SCOPES then nil
      when Prism::DefNode, Prism::ConstantWriteNode, Prism::ConstantPathWriteNode
        yield node unless analysis.skipped?(node)
      when Prism::CallNode then each_singleton_call_member(analysis, node, &block)
      else node.compact_child_nodes.each { |child| each_singleton_member(analysis, child, &block) }
      end
    end

    def each_singleton_call_member(analysis, call, &block)
      return unless call.receiver.nil?

      if SINGLETON_MEMBER_CALLS.include?(call.name)
        yield call unless analysis.skipped?(call)
      else
        call.compact_child_nodes.each { |child| each_singleton_member(analysis, child, &block) }
      end
    end

    def singleton_failure(path, node)
      location = "#{path}:#{node.location.start_line}:"
      case node
      when Prism::DefNode
        return "#{location} [SingletonClassDef] define #{node.name} as `def self.#{node.name}`" if node.receiver.nil?

        "#{location} [SingletonClassDef] move `def self.#{node.name}` out of `class << self`" if node.receiver.is_a?(Prism::SelfNode)
      when Prism::CallNode
        "#{location} [SingletonClassMember] `#{node.name}` inside `class << self` is read as an instance-side member; " \
          'move it out of `class << self` or `# @rbs skip` it'
      else
        name = node.is_a?(Prism::ConstantWriteNode) ? node.name : node.target.slice
        "#{location} [SingletonClassMember] constant #{name} inside `class << self` is read as a constant of the enclosing class; " \
          'move it out of `class << self` or `# @rbs skip` it'
      end
    end

    def value_class_block_diagnostics(analysis)
      return [] unless analysis.source.include?('Data') || analysis.source.include?('Struct')

      value_class_calls(analysis).flat_map do |call|
        kind = ValueClasses.kind(call)
        block_defs(call.block).map { |definition| value_class_block_failure(analysis.path, definition, kind) }
      end
    end

    def value_class_calls(analysis)
      analysis.prism_namespaces.flat_map do |namespace|
        node = namespace.node
        assigned = analysis.body_statements(node).filter_map { |statement| statement.value if ValueClasses.assignment_kind(statement) }
        inherited = node.is_a?(Prism::ClassNode) && ValueClasses.kind(node.superclass) ? [node.superclass] : []
        (assigned + inherited).map { |expression| LiteralInference.unwrap_freeze(expression) }
      end
    end

    def block_defs(block)
      definitions = []
      return definitions unless block.is_a?(Prism::BlockNode) && block.body

      SourceAnalysis.each_node(block.body, prune: NESTED_SCOPES) { |node| definitions << node if node.is_a?(Prism::DefNode) }
      definitions
    end

    def value_class_block_failure(path, definition, kind)
      "#{path}:#{definition.location.start_line}: [ValueClassBlockDef] define #{definition.name} in a " \
        "`class CONST < #{kind == :data ? 'Data.define' : 'Struct.new'}(...)` body, where it is typed and checked"
    end

    def required_method_type_diagnostics(analysis)
      rules = Conventions.current.aliases.select(&:require_typed)
      return [] if rules.empty?

      analysis.inline_namespaces.flat_map { |namespace| required_method_failures(analysis.path, namespace, rules) }
    rescue SourceError
      []
    end

    def required_method_failures(path, namespace, rules)
      targets = matched_targets(namespace)
      defs = Passes.instance_defs(namespace.decl.members).to_h { |member| [member.name, member] }
      seen = Set.new

      rules.select { |rule| targets.include?(rule.on) }.filter_map { |rule| missing_type_failure(path, rule, defs, seen) }
    end

    def missing_type_failure(path, rule, defs, seen)
      method = defs[rule.target_name]
      return unless method&.method_type&.empty? && seen.add?([method.location.start_line, rule.target_name])

      "#{path}:#{method.location.start_line}: [RequiredMethodType] ##{rule.target_name} needs an inline type (#{rule.alias_name} is aliased from it)"
    end

    def matched_targets(namespace)
      candidates = Set.new
      body_scope = namespace.segments.map(&:name)

      namespace.decl.members.each do |member|
        next unless member.is_a?(RBS::AST::Ruby::Members::IncludeMember)

        candidates.merge(lexical_candidates(member.module_name, body_scope))
      end
      if namespace.decl.is_a?(RBS::AST::Ruby::Declarations::ClassDecl) && namespace.decl.super_class
        candidates.merge(lexical_candidates(namespace.decl.super_class.type_name, body_scope[0...-1]))
      end
      candidates
    end

    def lexical_candidates(type_name, scope)
      return [type_name.to_s] if type_name.absolute?

      names = [*type_name.namespace.path, type_name.name].map(&:to_s)
      scope.size.downto(0).map { |depth| "::#{(scope.first(depth) + names).join('::')}" }
    end

    def report(failures)
      if failures.empty?
        @stdout.puts('lint-inline: all inline annotations are within the native grammar')
      else
        @stderr.puts("lint-inline: #{failures.size} diagnostic(s):")
        failures.each { |failure| @stderr.puts("  #{failure}") }
      end
    end
  end
end
