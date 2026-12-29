require 'rbs'
require_relative 'error'
require_relative 'source_analysis'

module SteepKit
  # Reports relative type names in inline RBS annotations that are silently
  # captured by an enclosing namespace when a top-level constant with the same
  # name exists (e.g. bare `String` inside `module Core` when `Core::String`
  # exists, or `Ai` inside `module Avo` when `Avo::Ai` exists).
  class LintShadowedTypes
    class Finding
      attr_reader :path, :line, :written, :resolved

      def initialize(path:, line:, written:, resolved:)
        @path = path
        @line = line
        @written = written
        @resolved = resolved
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [path, line, written, resolved] == [other.path, other.line, other.written, other.resolved]
      end
      alias eql? ==

      def hash
        [path, line, written, resolved].hash
      end
    end

    def self.core_type_names
      @core_type_names ||= begin
        env = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
        (env.class_decls.keys + env.class_alias_decls.keys + env.constant_decls.keys)
          .filter_map { |name| name.name.to_s if name.namespace.empty? }
          .to_set
          .freeze
      end
    end

    class Scanner
      def initialize(known:, top_level:)
        @known = known
        @top_level = top_level
      end

      def scan(analysis)
        @path = analysis.path
        @findings = []
        analysis.inline_result.declarations.each { |decl| walk_declaration(decl, []) }
        @findings.uniq
      rescue SourceError
        []
      end

      private

      def walk_declaration(decl, scopes)
        case decl
        when RBS::AST::Ruby::Declarations::ClassDecl
          check_superclass(decl.super_class, scopes)
          walk_namespace(decl, decl.class_name, scopes)
        when RBS::AST::Ruby::Declarations::ModuleDecl
          walk_namespace(decl, decl.module_name, scopes)
        when RBS::AST::Ruby::Declarations::ConstantDecl
          check_type(decl.type_annotation&.type, decl.location.start_line, scopes)
        end
      end

      def walk_namespace(decl, name, scopes)
        next_scopes = scopes + [qualify(name, scopes)]
        decl.members.each do |member|
          member.is_a?(RBS::AST::Ruby::Declarations::Base) ? walk_declaration(member, next_scopes) : check_member(member, next_scopes)
        end
      end

      def qualify(name, scopes)
        written = name.to_s.delete_prefix('::')
        name.absolute? || scopes.empty? ? written : "#{scopes.last}::#{written}"
      end

      def check_superclass(super_class, scopes)
        return unless super_class&.type_annotation

        line = super_class.location.start_line
        super_class.type_args.each { |arg| check_type(arg, line, scopes) }
      end

      def check_member(member, scopes)
        case member
        when RBS::AST::Ruby::Members::DefMember then check_def_member(member, scopes)
        when RBS::AST::Ruby::Members::AttributeMember, RBS::AST::Ruby::Members::InstanceVariableMember
          check_type(member.type, member.location.start_line, scopes)
        when RBS::AST::Ruby::Members::ModuleSelfMember then check_module_self(member, scopes)
        when RBS::AST::Ruby::Members::MixinMember
          member.type_args.each { |arg| check_type(arg, member.location.start_line, scopes) }
        end
      end

      def check_module_self(member, scopes)
        line = member.location.start_line
        check_type_name(member.name, line, scopes)
        member.args.each { |arg| check_type(arg, line, scopes) }
      end

      def check_def_member(member, scopes)
        return if member.method_type.empty?

        line = member.location.start_line
        member.overloads.each do |overload|
          method_type = overload.method_type
          method_type.type_params.each { |param| check_type(param.upper_bound_type, line, scopes) }
          method_type.each_type { |type| check_type(type, line, scopes) }
          method_type.block&.type&.each_type { |type| check_type(type, line, scopes) }
        end
      end

      def check_type(type, line, scopes)
        return unless type

        type.map_type_name do |name, *|
          check_type_name(name, line, scopes)
          name
        end
      end

      def check_type_name(name, line, scopes)
        return if name.absolute? || !name.class? || scopes.empty?

        written = name.to_s
        return unless top_level_exists?(written)

        captor = scopes.reverse.find { |scope| @known.include?("#{scope}::#{written}") }
        @findings << Finding.new(path: @path, line:, written:, resolved: "#{captor}::#{written}") if captor
      end

      def top_level_exists?(written)
        written.include?('::') ? @known.include?(written) : @top_level.include?(written)
      end
    end

    def initialize(signature_kinds: {}, stdout: $stdout, stderr: $stderr)
      @signature_kinds = signature_kinds
      @stdout = stdout
      @stderr = stderr
    end

    def run(analyses)
      known = known_names(analyses)
      scanner = Scanner.new(known:, top_level: top_level_names(known))
      findings = analyses.flat_map { |analysis| scanner.scan(analysis) }

      report(findings)
      findings.empty? ? 0 : 1
    end

    private

    def known_names(analyses)
      names = @signature_kinds.keys.to_set
      analyses.each do |analysis|
        analysis.declared_kinds.each { |pair| add_with_parents(names, pair.first) }
        collect_constant_names(analysis, names)
      rescue SourceError
        nil
      end
      names
    end

    def add_with_parents(names, name)
      names << name

      parts = name.split('::')
      (1...parts.size).each { |size| names << parts.first(size).join('::') }
    end

    def collect_constant_names(analysis, names)
      analysis.constant_decls.each do |decl|
        entry = analysis.constant_table.entry_at(decl.node)
        names << entry.qualified_name.delete_prefix('::') if entry
      end
    end

    def top_level_names(known)
      names = self.class.core_type_names.dup
      known.each { |name| names << name unless name.include?('::') }
      names
    end

    def report(findings)
      if findings.empty?
        @stdout.puts('lint-shadowed-types: no shadowed inline type names')
      else
        @stderr.puts("lint-shadowed-types: #{findings.size} shadowed type name(s):")
        findings.each do |finding|
          @stderr.puts("  #{finding.path}:#{finding.line}: [ShadowedTypeName] `#{finding.written}` resolves to #{finding.resolved} — anchor it as ::#{finding.written}")
        end
      end
    end
  end
end
