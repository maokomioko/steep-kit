require_relative 'literal_inference'
require_relative 'source_analysis'

module SteepKit
  # Cross-file view of the analysed sources: namespace kinds, superclasses, and members.
  class Project
    attr_reader :analyses

    # signature_kinds: the host's own RBS (SignatureKinds#call).
    def initialize(analyses, signature_kinds: {})
      @analyses = analyses
      @signature_kinds = signature_kinds
    end

    # Qualified name => :class | :module; an implicit compact-path parent takes
    # the kind the host's RBS declares for it, else module, as under Zeitwerk.
    def kinds
      @kinds ||= begin
        declared = analyses.flat_map(&:declared_kinds)
        kinds = declared.each_with_object({}) { |(name, kind), acc| acc[name] = kind unless acc[name] == :class }
        declared.flat_map { |name, _kind| parents_of(name) }.each { |parent| kinds[parent] ||= @signature_kinds.fetch(parent, :module) }
        kinds
      end
    end

    def inline_members_at(segments)
      members_index.fetch(SourceAnalysis.qualified_name(segments), [])
    end

    # Qualified names of all classes in the project inheriting (directly or
    # transitively) from any class in `base_names`, excluding `base_names` themselves.
    def descendants_of(base_names)
      bases = base_names.to_set
      matched = bases.dup

      loop do
        added = superclasses.select { |name, parent| !matched.include?(name) && matched.include?(parent) }.keys
        break if added.empty?

        matched.merge(added)
      end
      matched - bases
    end

    private

    def members_index
      @members_index ||= analyses.each_with_object({}) do |analysis, index|
        analysis.inline_namespaces.each do |namespace|
          (index[SourceAnalysis.qualified_name(namespace.segments)] ||= []).concat(namespace.decl.members)
        end
      end
    end

    def superclasses
      @superclasses ||= analyses.each_with_object({}) do |analysis, map|
        analysis.prism_namespaces.each do |namespace|
          next unless namespace.node.is_a?(Prism::ClassNode) && namespace.node.superclass

          parent = resolve_superclass(namespace)
          map[SourceAnalysis.qualified_name(namespace.segments)] = parent if parent
        end
      end
    end

    def resolve_superclass(namespace)
      type_name = LiteralInference.constant_type_name(namespace.node.superclass) or return

      names = [*type_name.namespace.path, type_name.name].map(&:to_s)
      return names.join('::') if type_name.absolute?

      find_known_name(namespace.segments[0...-1].map(&:name), names) || names.join('::')
    end

    def find_known_name(scope, names)
      scope.size.downto(0) do |depth|
        candidate = (scope.first(depth) + names).join('::')
        return candidate if kinds.key?(candidate) || @signature_kinds.key?(candidate)
      end
      nil
    end

    def parents_of(name)
      parts = name.split('::')
      (1...parts.size).map { |size| parts.first(size).join('::') }
    end
  end
end
