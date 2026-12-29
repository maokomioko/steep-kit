require 'prism'
require 'rbs'
require 'rubydex'
require 'uri'
require_relative 'constant_literal_inference'
require_relative 'literal_inference'
require_relative 'paths'
require_relative 'source_analysis'
require_relative 'workspace_graph'

module SteepKit
  # Check literal symbol arguments to supported hash methods against the
  # record keys of constant receivers resolved by Rubydex.
  class LintConstantAccess
    SINGLE_KEY_METHODS = %i[[] fetch key? has_key? include? member?].freeze
    MULTI_KEY_METHODS = %i[values_at slice except].freeze

    class RecordConstant
      attr_reader :fqn, :keys

      def initialize(fqn:, keys:)
        @fqn = fqn
        @keys = keys
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && fqn == other.fqn && keys == other.keys
      end
      alias eql? ==

      def hash
        [self.class, fqn, keys].hash
      end
    end

    class Reference
      attr_reader :path, :line, :column, :record

      def initialize(path:, line:, column:, record:)
        @path = path
        @line = line
        @column = column
        @record = record
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [path, line, column, record] == [other.path, other.line, other.column, other.record]
      end
      alias eql? ==

      def hash
        [self.class, path, line, column, record].hash
      end
    end

    class Violation
      attr_reader :path, :line, :fqn, :key, :keys

      def initialize(path:, line:, fqn:, key:, keys:)
        @path = path
        @line = line
        @fqn = fqn
        @key = key
        @keys = keys
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [path, line, fqn, key, keys] == [other.path, other.line, other.fqn, other.key, other.keys]
      end
      alias eql? ==

      def hash
        [self.class, path, line, fqn, key, keys].hash
      end
    end

    def initialize(config:, stdout: $stdout, stderr: $stderr)
      @root = config.root.realpath
      @stdout = stdout
      @stderr = stderr
    end

    def run(analyses)
      records, aliases = scan_constants(analyses)
      violations = records.empty? ? [] : check(records, aliases, analyses)

      report(violations)
      violations.empty? ? 0 : 1
    end

    private

    def scan_constants(analyses)
      records = {}
      aliases = []

      analyses.each do |analysis|
        analysis.constant_decls.each do |decl|
          entry = analysis.constant_table.entry_at(decl.node)
          register(records, aliases, decl, entry) if entry
        end
      end
      [records, aliases]
    end

    def register(records, aliases, decl, entry)
      fqn = entry.qualified_name.delete_prefix('::')
      if (type = decl.type).is_a?(RBS::Types::Record)
        records[fqn] = RecordConstant.new(fqn:, keys: (records[fqn]&.keys.to_a | type.all_fields.keys).freeze)
      elsif (reference = constant_reference(entry.value_node))
        aliases << { fqn:, name: reference, nesting: entry.nesting }
      end
    end

    def constant_reference(node)
      node = LiteralInference.unwrap_freeze(node)
      node.slice if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
    end

    def check(records, aliases, analyses)
      graph = WorkspaceGraph.build(@root)
      expand_aliases(graph, records, aliases)
      violations(collect_references(graph, records.values), analyses)
    end

    # A single pass can follow an earlier alias, but does not revisit unresolved targets.
    def expand_aliases(graph, records, aliases)
      aliases.each do |candidate|
        target = resolve_target(graph, candidate)
        record = target && records[target.name]
        next unless record

        records[candidate[:fqn]] ||= RecordConstant.new(fqn: candidate[:fqn], keys: record.keys)
      end
    end

    def resolve_target(graph, candidate)
      name = candidate[:name]
      nesting = candidate[:nesting]

      if name.start_with?('::') || nesting.empty?
        graph[name.delete_prefix('::')]
      else
        graph.resolve_constant(name, nesting)
      end
    rescue StandardError
      nil
    end

    def collect_references(graph, records)
      records.flat_map do |record|
        reference_locations(graph, record).filter_map do |location|
          path = file_path(location)&.then { |file| Paths.relative_within(file, @root) }
          Reference.new(path:, line: location.start_line + 1, column: location.start_column, record:) if path
        end
      end
    end

    def reference_locations(graph, record)
      declaration = graph[record.fqn]
      case declaration
      when Rubydex::Constant, Rubydex::ConstantAlias, Rubydex::Namespace
        declaration.references.map(&:location)
      else
        []
      end
    end

    def file_path(location)
      uri = location.uri
      URI.decode_uri_component(uri.delete_prefix('file://')) if uri.start_with?('file://')
    end

    def violations(references, analyses)
      analyses_by_path = analyses.to_h { |analysis| [analysis.path, analysis] }
      found = references.group_by(&:path).flat_map do |path, refs|
        file_violations(path, refs, analyses_by_path[path])
      end

      found.sort_by { |violation| [violation.path, violation.line] }
    end

    def file_violations(path, refs, analysis)
      program = parsed_program(path, analysis)
      return [] unless program

      index = refs.to_h { |ref| [[ref.line, ref.column], ref.record] }
      violations = []

      SourceAnalysis.each_node(program) do |node|
        violations.concat(call_violations(path, index, node)) if node.is_a?(Prism::CallNode)
      end
      violations
    end

    def parsed_program(path, analysis)
      (analysis || SourceAnalysis.new(root: @root, path:)).prism.value
    rescue SourceError, SystemCallError
      nil
    end

    def call_violations(path, index, call)
      keys = literal_keys(call)
      return [] if keys.empty?

      record = referenced_record(index, call.receiver)
      return [] if record.nil?

      keys.reject { |key| record.keys.include?(key) }.map do |key|
        Violation.new(
          path:,
          line: call.location.start_line,
          fqn: record.fqn,
          key:,
          keys: record.keys
        )
      end
    end

    def literal_keys(call)
      arguments = call.arguments&.arguments || []
      if SINGLE_KEY_METHODS.include?(call.name)
        first = arguments.first
        first.is_a?(Prism::SymbolNode) ? [first.unescaped.to_sym] : []
      elsif MULTI_KEY_METHODS.include?(call.name)
        arguments.grep(Prism::SymbolNode).map { |argument| argument.unescaped.to_sym }
      else
        []
      end
    end

    def referenced_record(index, receiver)
      location = case receiver
                 when Prism::ConstantPathNode then receiver.name_loc
                 when Prism::ConstantReadNode then receiver.location
                 end

      index[[location.start_line, location.start_column]] if location
    end

    def report(violations)
      if violations.empty?
        @stdout.puts('lint-constant-access: all record-constant keys resolve')
      else
        @stderr.puts("lint-constant-access: #{violations.size} violation(s):")
        violations.each do |violation|
          @stderr.puts(
            "  #{violation.path}:#{violation.line}: :#{violation.key} is not a key of " \
              "#{violation.fqn} (keys: #{violation.keys.sort.join(', ')})"
          )
        end
      end
    end
  end
end
