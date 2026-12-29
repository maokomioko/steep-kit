require 'pathname'
require_relative '../path_patterns'
require_relative '../paths'

module SteepKit
  module Boundaries
    # The files a list of patterns names: every match must be a regular file inside the repository root (a pattern that
    # matches nothing, and a match that cannot be read, are errors), `exclude` is applied, and a path that reaches
    # another matched path through a symlink, even a symlinked directory, is dropped so each file is read once. Each
    # problem is reported once, however many calls name the same pattern or path.
    class Discovery
      attr_reader :errors, :matched

      def initialize(root:, label:, exclude: [])
        @root_str = root.to_s
        @real_root = root.realpath.to_s
        @label = label
        @exclude = exclude
        @errors = []
        @matched = Set.new
        @expanded = {}
        @verdicts = {}
        @real_dirs = {}
        @targets = {}
      end

      # The sorted paths the patterns match that are readable, excluding duplicate links; `matched` collects every
      # match that was not excluded.
      def files(patterns)
        readable = patterns.flat_map { |pattern| expand(pattern) }.uniq.sort.select { |path| readable?(path) }
        found = readable.to_set

        readable.reject { |path| duplicate_link?(path, found) }.freeze
      end

      # Whether a match of the patterns that `exclude` did not remove could not be read (reported once in `errors`).
      def failed?(patterns)
        patterns.flat_map { |pattern| expand(pattern) }.any? { |path| @verdicts[path].nil? }
      end

      # Whether any of the patterns matches a file, before `exclude`.
      def matches?(patterns)
        patterns.any? { |pattern| expand(pattern).any? }
      end

      def excluded?(path)
        @exclude.any? { |pattern| PathPatterns.matches?(path, pattern) }
      end

      private

      def expand(pattern)
        @expanded.fetch(pattern) do
          matches = Dir.glob(pattern, base: @root_str).filter_map do |match|
            clean = clean_match(match)
            clean unless File.directory?(File.join(@root_str, clean))
          end

          @errors << "#{@label} #{pattern} matches no file (fix or remove the pattern)" if matches.empty?
          @expanded[pattern] = matches
        end
      end

      def clean_match(match)
        return match unless match.start_with?('.') || match.include?('//') || match.include?('/.')

        Pathname(match).cleanpath.to_s
      end

      def readable?(path)
        @verdicts.fetch(path) { @verdicts[path] = verdict(path) }
      end

      def verdict(path)
        return false if excluded?(path)

        @matched << path

        absolute = File.join(@root_str, path)
        stat = File.lstat(absolute)
        return symlink_verdict(path, absolute) if stat.symlink?
        return unreadable(path, 'is not a readable file') unless stat.file?

        directory_verdict(path)
      rescue SystemCallError => e
        unreadable(path, "cannot be read: #{e.message}")
      end

      def symlink_verdict(path, absolute)
        return unreadable(path, 'is not a readable file') unless File.file?(absolute)

        real = File.realpath(absolute)
        return unreadable(path, 'resolves outside the repository root') unless Paths.within?(real, @real_root)

        @targets[path] = relative_to_root(real)
        true
      end

      # A regular file is a link only when a directory above it is one: its target is the real directory plus its name.
      def directory_verdict(path)
        directory = File.dirname(path)
        real = real_directory(directory)
        return unreadable(path, 'resolves outside the repository root') unless real

        @targets[path] = File.join(real, File.basename(path)).delete_prefix('./') unless real == directory
        true
      end

      def real_directory(directory)
        return @real_dirs[directory] if @real_dirs.key?(directory)

        real = directory == '.' ? @real_root : File.realpath(File.join(@root_str, directory))
        @real_dirs[directory] = Paths.within?(real, @real_root) ? relative_to_root(real) : nil
      end

      def relative_to_root(real)
        real == @real_root ? '.' : real.delete_prefix("#{@real_root}#{File::SEPARATOR}")
      end

      def duplicate_link?(path, found)
        target = @targets[path]
        !target.nil? && target != path && found.include?(target)
      end

      def unreadable(path, reason)
        @errors << "#{path}: #{reason}"
        nil
      end
    end
  end
end
