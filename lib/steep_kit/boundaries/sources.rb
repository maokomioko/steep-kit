require 'pathname'
require_relative '../path_patterns'
require_relative '../paths'

module SteepKit
  module Boundaries
    # The files scanned for constant references. A pattern that matches nothing, and a match that cannot be read as
    # a file inside the root, are errors rather than silently missing files.
    class Sources
      attr_reader :errors

      def initialize(root:, settings:)
        @root = root
        @root_str = root.to_s
        @settings = settings
        @errors = []
        @dir_inside = {}
      end

      def files
        real_root = @root.realpath.to_s
        matches = @settings.sources.flat_map { |pattern| expand(pattern) }

        matches.uniq.sort.select { |path| scannable?(path, real_root) }.freeze
      end

      private

      def expand(pattern)
        matches = Dir.glob(pattern, base: @root_str).filter_map do |match|
          clean = clean_match(match)
          clean unless File.directory?(File.join(@root_str, clean))
        end

        @errors << "boundaries.sources #{pattern} matches no file (fix or remove the pattern)" if matches.empty?

        matches
      end

      def clean_match(match)
        return match unless match.start_with?('.') || match.include?('//') || match.include?('/.')

        Pathname(match).cleanpath.to_s
      end

      def scannable?(path, real_root)
        return false if @settings.exclude.any? { |pattern| PathPatterns.matches?(path, pattern) }

        absolute = File.join(@root_str, path)
        stat = File.lstat(absolute)
        return check_symlink(path, absolute, real_root) if stat.symlink?
        return unreadable(path, 'is not a readable file') unless stat.file?

        dir_inside?(File.dirname(path), real_root) || unreadable(path, 'resolves outside the repository root')
      rescue SystemCallError => e
        unreadable(path, "cannot be read: #{e.message}")
      end

      def check_symlink(path, absolute, real_root)
        return unreadable(path, 'is not a readable file') unless File.file?(absolute)

        Paths.within?(File.realpath(absolute), real_root) || unreadable(path, 'resolves outside the repository root')
      end

      def dir_inside?(dir, real_root)
        return @dir_inside[dir] if @dir_inside.key?(dir)

        real_dir = dir == '.' ? real_root : File.realpath(File.join(@root_str, dir))
        @dir_inside[dir] = Paths.within?(real_dir, real_root)
      end

      def unreadable(path, reason)
        @errors << "#{path}: #{reason}"
        nil
      end
    end
  end
end
