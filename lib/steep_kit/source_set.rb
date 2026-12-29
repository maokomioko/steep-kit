require_relative 'source_files'

module SteepKit
  class SourceSet
    def initialize(config:)
      @config = config
      @cache = {}
    end

    def analyses
      @cache.values
    end

    def refresh(paths: nil)
      return reload if paths.nil?

      previous = paths.map { |path| @cache[path]&.declared_kinds }
      changed = paths.filter_map { |path| refresh_analysis(path) }
      return reload unless previous == changed.map(&:declared_kinds)

      affected_paths(paths, changed)
    end

    private

    def reload
      paths = SourceFiles.new(root: @config.root, exclude: @config.exclude_patterns).expand(@config.expand_signature_paths)
      @cache = paths.to_h { |path| [path, cached_analysis(path)] }

      nil
    end

    def refresh_analysis(path)
      unless @config.root.join(path).file?
        @cache.delete(path)
        return
      end

      SourceFiles.new(root: @config.root, exclude: @config.exclude_patterns).expand([path])

      analysis = cached_analysis(path)
      analysis.inline

      analysis
    end

    def affected_paths(paths, changed)
      names = changed.flat_map(&:declared_kinds).to_set(&:first)
      affected = analyses.filter_map do |analysis|
        analysis.path if analysis.declared_kinds.any? { |name, _| names.include?(name) }
      end

      paths | affected
    end

    def cached_analysis(path)
      cached = @cache[path]
      return cached if cached && File.binread(@config.root.join(path)) == cached.source.b

      @cache[path] = SourceAnalysis.new(root: @config.root, path:)
    end
  end
end
