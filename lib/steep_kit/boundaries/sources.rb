require 'pathname'
require_relative '../path_patterns'
require_relative '../paths'

module SteepKit
  module Boundaries
    # The files scanned for constant references. A pattern that matches nothing, and a match that cannot be read as
    # a file inside the root, are errors rather than silently missing files. An extensionless file whose first line is
    # a shebang naming something other than Ruby is not Ruby and is left out; a path that reaches another matched file
    # through a symlink, even a symlinked directory, is left out too, so each file is scanned once.
    class Sources
      SHEBANG_BYTES = 1024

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
        matches = patterns.flat_map { |pattern| expand(pattern) }

        readable = matches.uniq.sort.select { |path| scannable?(path, real_root) }

        classify(readable, real_root)
      end

      private

      def classify(readable, real_root)
        readable.reject { |path| duplicate_link?(path, readable, real_root) || foreign_script?(path) }.freeze
      end

      def patterns
        @settings.sources
      end

      def label
        'boundaries.sources'
      end

      def excluded?(path)
        @settings.exclude.any? { |pattern| PathPatterns.matches?(path, pattern) }
      end

      def expand(pattern)
        matches = Dir.glob(pattern, base: @root_str).filter_map do |match|
          clean = clean_match(match)
          clean unless File.directory?(File.join(@root_str, clean))
        end

        @errors << "#{label} #{pattern} matches no file (fix or remove the pattern)" if matches.empty?

        matches
      end

      def clean_match(match)
        return match unless match.start_with?('.') || match.include?('//') || match.include?('/.')

        Pathname(match).cleanpath.to_s
      end

      def scannable?(path, real_root)
        return false if excluded?(path)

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

      def duplicate_link?(path, readable, real_root)
        target = Pathname(File.realpath(File.join(@root_str, path))).relative_path_from(Pathname(real_root)).to_s
        target != path && readable.include?(target)
      end

      def foreign_script?(path)
        return false unless File.extname(File.basename(path)).empty?

        first_line = File.open(File.join(@root_str, path), 'rb') { |file| file.gets("\n", SHEBANG_BYTES) }

        first_line.to_s.start_with?('#!') && !first_line.downcase.include?('ruby')
      rescue SystemCallError => e
        unreadable(path, "cannot be read: #{e.message}")
        true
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
