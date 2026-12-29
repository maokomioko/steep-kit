require 'find'
require_relative '../path_patterns'
require_relative '../paths'
require_relative 'path_list'
require_relative 'records'
require_relative 'scanned_directories'

module SteepKit
  module Boundaries
    # Where the scan leaves something unguarded: no sources at all, a package or host directory nothing is scanned
    # under, and a Ruby or template file (or a symlinked directory) under a package or host directory that is neither
    # scanned, left out nor excluded.
    class Coverage
      def initialize(root:, settings:, packages:, sources:, kinds:)
        @root_str = root.to_s
        @real_root = root.realpath.to_s
        @settings = settings
        @packages = packages
        @sources = sources
        @kinds = kinds
        @host = settings.host.select { |directory| root.join(directory).directory? }
      end

      def errors
        [*empty_sources, *unscanned_packages, *missing_host, *uncovered]
      end

      private

      def empty_sources
        @sources.files.empty? ? ['boundaries.sources matched no files'] : []
      end

      def unscanned_packages
        owned = @sources.files.to_set { |path| @packages.owner(path) }
        @packages.names.reject { |name| owned.include?(name) }.map { |name| "package #{name} has no scanned files; check boundaries.sources" }
      end

      # Every host entry the user wrote must be a directory; the default entries may be absent.
      def missing_host
        return [] unless @settings.host_configured?

        (@settings.host - @host).map do |directory|
          suffix = PathPatterns.glob?(directory) ? ' (globs are not supported)' : ''
          "boundaries.host #{directory} matches no directory#{suffix}"
        end
      end

      def uncovered
        roots = PathPatterns.collapse_directories(@packages.names + @host)
        found = roots.flat_map { |directory| walk(directory) }

        found.group_by { |path, _kind| directory_of(path) }.sort_by(&:first).flat_map { |directory, entries| messages(directory, entries) }
      end

      def walk(directory)
        found = []
        Find.find(File.join(@root_str, directory, '')) { |absolute| found << entry(absolute) }
        found.compact
      end

      # [path, :file] or [path, :link] for a Ruby or template file, or a symlinked directory, nothing guards.
      def entry(absolute)
        path = absolute.delete_prefix("#{@root_str}#{File::SEPARATOR}")
        stat = File.lstat(absolute)
        return [path, :file] if stat.file? && uncovered_file?(path)
        return unless stat.symlink?

        kind = link_kind(path, absolute)
        [path, kind] if kind
      rescue SystemCallError
        nil
      end

      def uncovered_file?(path)
        @kinds.candidate?(path) && !guarded?(path)
      end

      # A symlink to a Ruby or template file is a file unless its target is scanned under its own path; a symlink to a
      # directory is a link; a dangling link is neither.
      def link_kind(path, absolute)
        return :link if File.directory?(absolute) && !link_guarded?(path)
        return unless File.file?(absolute) && uncovered_file?(path)

        :file unless @sources.matched.include?(target_of(absolute))
      end

      def target_of(absolute)
        File.realpath(absolute).delete_prefix("#{@real_root}#{File::SEPARATOR}")
      end

      def guarded?(path)
        @sources.matched.include?(path) || @sources.excluded?(path)
      end

      # A linked directory is read when an explicit pattern reaches a file through it, and accepted when `exclude`
      # matches it or what lies below it (`dir/**`).
      def link_guarded?(path)
        matched_directories.include?(path) || @sources.excluded?(path) || @sources.excluded?("#{path}/x")
      end

      def matched_directories
        @matched_directories ||= ScannedDirectories.call(@sources.matched)
      end

      # The package that owns the path, or the host directory it lies in.
      def directory_of(path)
        owner = @packages.owner(path)
        owner == HOST ? @host.find { |directory| Paths.within?(path, directory) } : owner
      end

      def messages(directory, entries)
        files, links = entries.partition { |_path, kind| kind == :file }.map { |group| group.map(&:first).sort }
        (files.empty? ? [] : [file_error(directory, files)]) + links.map { |path| link_error(path) }
      end

      def file_error(directory, paths)
        count = paths.size == 1 ? '1 file is' : "#{paths.size} files are"

        "#{directory}: #{count} matched by neither boundaries.sources nor boundaries.exclude (#{PathList.call(paths)}): " \
          'widen boundaries.sources or extend boundaries.exclude'
      end

      def link_error(path)
        "#{path}: a symlinked directory is not followed (list it in a boundaries.sources pattern or add it to boundaries.exclude)"
      end
    end
  end
end
