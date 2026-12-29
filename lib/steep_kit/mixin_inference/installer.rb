module SteepKit
  module MixinInference
    # Adds only declarations that are absent from the environment: sources
    # may declare nested classes or aliases themselves, and re-resolving runs
    # the installer over its own earlier reopenings.
    class Installer
      BUFFER_NAME = 'steep-kit/mixin-inference.rbs'.freeze

      MIXIN_MEMBERS = {
        RBS::AST::Members::Include => RBS::AST::Members::Include,
        RBS::AST::Ruby::Members::IncludeMember => RBS::AST::Members::Include,
        RBS::AST::Members::Extend => RBS::AST::Members::Extend,
        RBS::AST::Ruby::Members::ExtendMember => RBS::AST::Members::Extend
      }.freeze

      def initialize(environment)
        @environment = environment
        @resolver = RBS::Resolver::TypeNameResolver.build(environment)
        @concerns = Config.steep_settings.concern_class_methods ? ConcernClassMethods.index(environment, @resolver) : ConcernClassMethods::Index.empty
        @known_leaves = MixinInference.known_leaves | @concerns.leaves
      end

      def call
        return if @known_leaves.empty? && MixinInference.known_superclasses.empty?

        namespaces = []
        reopenings = environment.class_decls.flat_map do |name, entry|
          declarations = reopenings_for(name, entry)
          namespaces.concat(namespace_names(name)) if declarations.any?
          declarations
        end

        add_source(missing_namespaces(namespaces) + reopenings)
      end

      private

      attr_reader :environment

      def reopenings_for(name, entry)
        super_class = matched_superclass(entry)
        return [] unless super_class || entry.each_decl.any? { |decl| decl.members.any? { |member| possible_known_mixin?(member) } }

        members = resolved_members(entry)
        return [] unless super_class || MixinInference.includes_known_mixin?(members) || @concerns.matched?(name, members)

        inferred = inferred_for(name, members, super_class)
        declarations = inferred.any? ? [reopening(entry, name, inferred)] : []

        declarations.concat(nested_reopenings(name, members, super_class))
      end

      def inferred_for(name, members, super_class)
        configured = MixinInference.inferred_members(members, super_class)
        configured + @concerns.extensions_for(name, members, existing: configured)
      end

      def nested_reopenings(namespace_name, members, super_class)
        seen = Set.new
        MixinInference.matching_nested_classes(members, super_class).filter_map do |rule|
          next unless seen.add?(rule.name)

          nested_class_reopening(namespace_name, rule)
        end
      end

      # A constant or alias owns its type; only a class or module is merged.
      def nested_class_reopening(namespace_name, rule)
        name = RBS::TypeName[namespace_name.to_namespace, rule.name]
        entry = environment.constant_entry(name)

        case entry
        when nil then MixinInference.nested_class_decl(rule, name)
        when RBS::Environment::ClassEntry, RBS::Environment::ModuleEntry
          merge_nested_class(entry, name, rule)
        end
      end

      def merge_nested_class(entry, name, rule)
        super_class = missing_superclass(entry, rule)
        inferred = missing_nested_mixins(entry, rule)
        return if super_class.nil? && inferred.empty?

        entry.is_a?(RBS::Environment::ClassEntry) ? RbsBuilder.class_decl(name, inferred, super_class:) : RbsBuilder.module_decl(name, inferred)
      end

      def missing_superclass(entry, rule)
        return unless rule.superclass && entry.is_a?(RBS::Environment::ClassEntry)
        return if entry.each_decl.any?(&:super_class)

        rule.superclass
      end

      def missing_nested_mixins(entry, rule)
        members = resolved_members(entry)
        includes = rule.includes.reject { |mod| MixinInference.included?(members, mod) }.map { |mod| RbsBuilder.include_member(mod) }
        extends = rule.extends.reject { |mod| MixinInference.extended?(members, mod) }.map { |mod| RbsBuilder.extend_member(mod) }

        includes + extends
      end

      def matched_superclass(entry)
        return unless entry.is_a?(RBS::Environment::ClassEntry)

        entry.context_decls.each do |context, decl|
          super_class = decl.super_class or next
          name = super_class.is_a?(RBS::AST::Declarations::Class::Super) ? super_class.name : super_class.type_name
          resolved = @resolver.resolve(name, context: [context, entry.name]) || name

          return resolved if MixinInference.known_superclass?(resolved)
        end

        nil
      end

      def possible_known_mixin?(member)
        case member
        when RBS::AST::Members::Include then @known_leaves.include?(member.name.name)
        when RBS::AST::Ruby::Members::IncludeMember then @known_leaves.include?(member.module_name.name)
        else false
        end
      end

      # Steep hands in unchanged files resolved and edited ones as written, so
      # mixins are resolved per declaration to match across updates.
      def resolved_members(entry)
        entry.context_decls.flat_map do |context, decl|
          decl.members.map { |member| resolved_mixin(member, [context, entry.name]) }
        end
      end

      def resolved_mixin(member, context)
        klass = MIXIN_MEMBERS[member.class] or return member

        name = member.is_a?(RBS::AST::Members::Base) ? member.name : member.module_name
        RbsBuilder.mixin(klass, @resolver.resolve(name, context:) || name)
      end

      def reopening(entry, name, members)
        entry.is_a?(RBS::Environment::ClassEntry) ? RbsBuilder.class_decl(name, members) : RbsBuilder.module_decl(name, members)
      end

      # A reopening of `::Outer::Inner::Create` needs `::Outer` and
      # `::Outer::Inner` declared; compact-path Ruby sources leave them out.
      def missing_namespaces(names)
        names.uniq.filter_map { |name| RbsBuilder.module_decl(name, []) unless environment.constant_entry(name) }
      end

      def namespace_names(type_name)
        path = type_name.namespace.path
        path.each_index.map { |index| RBS::TypeName[RBS::Namespace[path.take(index), true], path.fetch(index)] }
      end

      def add_source(declarations)
        return if declarations.empty?

        buffer = RBS::Buffer.new(name: BUFFER_NAME, content: RbsBuilder.write(declarations))
        _, directives, located_declarations = RBS::Parser.parse_signature(buffer)

        environment.add_source(RBS::Source::RBS.new(buffer, directives, located_declarations))
      end
    end
  end
end
