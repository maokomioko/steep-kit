require_relative 'source_analysis'

module SteepKit
  # Cross-file view of the analysed sources: namespace kinds and members.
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

    private

    def members_index
      @members_index ||= analyses.each_with_object({}) do |analysis, index|
        analysis.inline_namespaces.each do |namespace|
          (index[SourceAnalysis.qualified_name(namespace.segments)] ||= []).concat(namespace.decl.members)
        end
      end
    end

    def parents_of(name)
      parts = name.split('::')
      (1...parts.size).map { |size| parts.first(size).join('::') }
    end
  end
end
