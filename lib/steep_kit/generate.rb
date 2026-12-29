require_relative 'path_patterns'
require_relative 'project'
require_relative 'project_types'
require_relative 'signature_kinds'
require_relative 'source_set'

module SteepKit
  # Cold generation shares one parse across projection passes. Watch updates
  # refresh notified sources and projections sharing their namespaces.
  class Generate
    def initialize(config:)
      @config = config
      @sources = SourceSet.new(config:)
      @signature_kinds = SignatureKinds.new(
        root: config.root,
        projected_root: config.projected_root,
        exclude: [config.emit_path].compact
      )
      @project_types = ProjectTypes.new(config:)
    end

    def call(changes: nil)
      paths = @sources.refresh(paths: changed_paths(changes))
      @kinds = @signature_kinds.call unless paths

      project = Project.new(@sources.analyses, signature_kinds: @kinds)

      @project_types.call(project:, paths:)
    rescue Error, SystemCallError
      @kinds = nil
      raise
    end

    private

    def changed_paths(changes)
      return if changes.nil? || @kinds.nil?

      events = changes.filter_map do |path|
        absolute = Pathname(path).expand_path(@config.root)
        Paths.relative_within(absolute, @config.root)
      end.uniq
      return if events.any? { |path| signature_event?(path) }

      events.select { |path| source_event?(path) }
    end

    def signature_event?(path)
      return false unless path.end_with?('.rbs')
      return false unless Paths.within?(path, 'sig')

      !Paths.within?(path, @config.projected_root) && !(@config.emit_path && Paths.within?(path, @config.emit_path))
    end

    def source_event?(path)
      return false unless path.end_with?('.rb')
      return false if PathPatterns.excluded?(path, @config.exclude_patterns)

      @config.signature_patterns.any? { |pattern| PathPatterns.matches?(path, pattern) }
    end
  end
end
