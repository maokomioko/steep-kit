require 'fileutils'
require 'tempfile'
require_relative 'config'
require_relative 'error'
require_relative 'paths'

module SteepKit
  class OutputPlan
    class StaleError < ::SteepKit::Error
      def initialize(changes)
        super(['Generated RBS output is stale:', *changes.summary_lines].join("\n"))
      end
    end

    class ChangeSet
      attr_reader :changed_paths, :missing_paths, :stale_paths

      def initialize(changed_paths:, missing_paths:, stale_paths:)
        @changed_paths = changed_paths
        @missing_paths = missing_paths
        @stale_paths = stale_paths
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [changed_paths, missing_paths, stale_paths] == [other.changed_paths, other.missing_paths, other.stale_paths]
      end
      alias eql? ==

      def hash
        [self.class, changed_paths, missing_paths, stale_paths].hash
      end

      def write_paths
        (changed_paths + missing_paths).sort.freeze
      end

      def write_count
        write_paths.size
      end

      def delete_count
        stale_paths.size
      end

      def to_s
        "wrote #{write_count} and removed #{delete_count} file(s)"
      end

      def empty?
        changed_paths.empty? && missing_paths.empty? && stale_paths.empty?
      end

      def summary_lines
        [
          summary_line('changed', changed_paths),
          summary_line('missing', missing_paths),
          summary_line('stale', stale_paths)
        ].compact
      end

      private

      def summary_line(label, paths)
        "  #{label}: #{paths.join(', ')}" unless paths.empty?
      end
    end

    def initialize(root:, outputs:, output_root: Config::DEFAULT_PROJECTED_ROOT)
      @root = Pathname(root).expand_path
      @real_root = @root.realpath
      @resolved_directories = {}
      @output_root = @root.join(output_root)
      ensure_resolved_within_root!(@output_root, output_root)
      @outputs = normalize_outputs(outputs)
    end

    def check!
      change_set = changes
      raise StaleError, change_set unless change_set.empty?

      change_set
    end

    # The block sees every pending write before the first lands; raising aborts all.
    def write!
      change_set = changes
      change_set.write_paths.each { |path| yield path, @outputs.fetch(path) } if block_given?

      @resolved_directories.clear
      change_set.write_paths.each { |path| write_output(path) }
      change_set.stale_paths.each { |path| delete_stale(path) }

      change_set
    end

    private

    def changes
      missing, changed = @outputs.keys.sort.partition { |path| !destination(path).file? }
      changed.reject! { |path| File.binread(destination(path)) == @outputs.fetch(path).b }

      ChangeSet.new(
        changed_paths: changed.freeze,
        missing_paths: missing.freeze,
        stale_paths: (existing_output_paths - @outputs.keys).freeze
      )
    end

    def normalize_outputs(outputs)
      outputs.each_with_object({}) do |(path, content), normalized|
        relative = normalize_output_path(path)
        raise Error, "duplicate output path after normalization: #{relative}" if normalized.key?(relative)
        raise Error, "RBS content for #{relative} must be a String" unless content.is_a?(String)

        normalized[relative] = content.dup.freeze
      end.freeze
    end

    def normalize_output_path(path)
      pathname = Pathname(path.to_s)
      raise Error, "output path must be repo-relative: #{path}" if pathname.absolute?

      relative = pathname.cleanpath
      absolute = @root.join(relative).cleanpath

      ensure_within_root!(absolute, path)
      ensure_resolved_within_root!(absolute, path)

      raise Error, "output path must be under #{repo_relative(@output_root)}: #{path}" unless Paths.within?(absolute, @output_root)
      raise Error, "output path must end in .rbs: #{path}" unless relative.extname == '.rbs'

      relative.to_s
    end

    def ensure_within_root!(path, original)
      return if Paths.within?(path, @root)

      raise Error, "path escapes repository root: #{original}"
    end

    def ensure_resolved_within_root!(path, original)
      return if Paths.within?(resolved_path(path), @real_root)

      raise Error, "path resolves outside repository root: #{original}"
    end

    def resolved_path(path)
      return walked_path(path) if path.symlink?

      resolved_directory(path.dirname).join(path.basename)
    end

    def resolved_directory(directory)
      @resolved_directories[directory.to_s] ||= walked_path(directory)
    end

    def walked_path(path)
      ancestor = path
      ancestor = ancestor.parent until ancestor.exist?
      ancestor.realpath.join(path.relative_path_from(ancestor)).cleanpath
    end

    def destination(path)
      @root.join(path)
    end

    def repo_relative(path)
      path.to_s.delete_prefix("#{@root}#{File::SEPARATOR}")
    end

    def existing_output_paths
      @output_root.glob('**/*.rbs').filter_map do |pathname|
        next unless pathname.file?

        ensure_resolved_within_root!(pathname, pathname)
        repo_relative(pathname)
      end.sort
    end

    # Staged as a non-.rbs dotfile so output globs and .rbs watchers skip it.
    def write_output(path)
      target = destination(path)
      ensure_resolved_within_root!(target, path)
      FileUtils.mkdir_p(target.dirname)

      Tempfile.create(['.steep-kit-', '.tmp'], target.dirname, binmode: true) do |temporary|
        temporary.write(@outputs.fetch(path))
        temporary.close
        File.chmod(0o644, temporary.path)
        File.rename(temporary.path, target)
      end
    end

    # A watch running beside the gate may have deleted it first.
    def delete_stale(path)
      File.delete(destination(path))
    rescue Errno::ENOENT
      nil
    end
  end
end
