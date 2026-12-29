require 'pathname'
require_relative 'error'
require_relative 'path_patterns'
require_relative 'paths'
require_relative 'source_analysis'

module SteepKit
  # Expands configured source paths (files or directories) into sorted,
  # repo-relative Ruby file paths, validating containment in the repo root.
  class SourceFiles
    def initialize(root:, exclude: [])
      @root = Pathname(root).expand_path
      @real_root = @root.realpath
      @real_directories = {}
      @exclude = exclude
    end

    def expand(paths)
      files = paths.flat_map { |path| expand_path(path) }
      prefix = "#{@root}#{File::SEPARATOR}"
      relative = files.map { |file| file.to_s.delete_prefix(prefix) }.uniq

      relative.reject! { |path| PathPatterns.excluded?(path, @exclude) } unless @exclude.empty?
      relative.sort.freeze
    end

    def analyses(paths)
      expand(paths).map { |path| SourceAnalysis.new(root: @root, path:) }
    end

    private

    def expand_path(path)
      candidate = validate_existing_path(path)
      return ruby_files_in(candidate) if candidate.directory?

      raise Error, "source path is not a file or directory: #{path}" unless candidate.file?
      raise Error, "source is not a Ruby file: #{path}" unless candidate.extname == '.rb'

      [candidate]
    end

    def ruby_files_in(directory)
      directory.glob('**/*.rb').select(&:file?).each { |file| ensure_resolved_within_root!(file, file) }
    end

    def validate_existing_path(path)
      path = Pathname(path.to_s)
      candidate = path.absolute? ? path.expand_path : @root.join(path).expand_path
      raise Error, "source path is outside the repository root: #{path}" unless Paths.within?(candidate, @root)
      raise Error, "source path does not exist: #{path}" unless candidate.exist?

      ensure_resolved_within_root!(candidate, path)
      candidate
    end

    def ensure_resolved_within_root!(candidate, path)
      return if Paths.within?(real_path(candidate), @real_root)

      raise Error, "source path resolves outside the repository root: #{path}"
    end

    # realpath(dir/name) == realpath(dir)/name unless name is a symlink.
    def real_path(candidate)
      return candidate.realpath if candidate.symlink?

      directory = candidate.dirname
      (@real_directories[directory.to_s] ||= directory.realpath).join(candidate.basename)
    end
  end
end
