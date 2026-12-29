require 'rbs'
require_relative 'config'
require_relative 'rbs_builder'

module SteepKit
  # Synthesizes empty parent `module` declarations in memory for compact-path
  # Ruby declarations (`class A::B::C`) whose ancestors are implicit directory
  # namespaces (e.g. Zeitwerk modules) with no explicit Ruby or RBS declaration.
  # Only Ruby inline sources are scanned so typos in classic RBS still fail.
  module ImplicitNamespaces
    BUFFER_NAME = 'steep-kit/implicit-namespaces.rbs'.freeze

    class Installer
      def initialize(environment)
        @environment = environment
      end

      def call
        names = missing_parent_names
        return if names.empty?

        declarations = names.map { |name| RbsBuilder.module_decl(name, []) }
        buffer = RBS::Buffer.new(name: BUFFER_NAME, content: RbsBuilder.write(declarations))
        _, directives, located = RBS::Parser.parse_signature(buffer)

        @environment.add_source(RBS::Source::RBS.new(buffer, directives, located))
      end

      private

      def missing_parent_names
        candidates = Set.new
        @environment.each_ruby_source do |source|
          source.declarations.each { |decl| collect_parents(decl, RBS::Namespace.root, candidates) }
        end
        candidates
          .reject { |name| @environment.constant_entry(name) }
          .sort_by { |name| [name.namespace.path.size, name.to_s] }
      end

      def collect_parents(decl, prefix, candidates)
        type_name = declaration_name(decl) or return

        full_name = qualify(type_name, prefix)
        add_ancestors(full_name, candidates)

        inner_prefix = full_name.to_namespace
        decl.members.each { |member| collect_parents(member, inner_prefix, candidates) } if decl.respond_to?(:members)
      end

      def declaration_name(decl)
        case decl
        when RBS::AST::Ruby::Declarations::ClassDecl then decl.class_name
        when RBS::AST::Ruby::Declarations::ModuleDecl then decl.module_name
        end
      end

      def qualify(type_name, prefix)
        return type_name if type_name.absolute?
        return type_name.with_prefix(prefix) if prefix.empty?

        first = type_name.namespace.path.first || type_name.name
        base = lexical_base(first, prefix)

        type_name.with_prefix(base)
      end

      def lexical_base(first, prefix)
        segments = prefix.path
        segments.size.downto(0) do |depth|
          scope = RBS::Namespace[segments.take(depth), true]
          return scope if @environment.constant_entry(RBS::TypeName[scope, first])
        end

        prefix
      end

      def add_ancestors(full_name, candidates)
        path = full_name.namespace.path
        path.each_index do |index|
          candidates << RBS::TypeName[RBS::Namespace[path.take(index), true], path.fetch(index)]
        end
      end
    end

    module EnvironmentPatch
      def unload(paths)
        super([*paths, BUFFER_NAME])
      end

      def resolve_type_names(...)
        Installer.new(self).call if Config.steep_settings.implicit_namespaces

        super
      end
    end

    def self.install!
      target = RBS::Environment
      target.prepend(EnvironmentPatch) unless target.ancestors.include?(EnvironmentPatch)
    end
  end
end

SteepKit::ImplicitNamespaces.install!
