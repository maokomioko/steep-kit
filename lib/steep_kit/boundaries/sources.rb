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
        @settings = settings
        @errors = []
      end

      def files
        real_root = @root.realpath
        matches = @settings.sources.flat_map { |pattern| expand(pattern) }
        matches.uniq.sort.select { |path| scannable?(path, real_root) }.freeze
      end

      private

      def expand(pattern)
        matches = Dir.glob(pattern, base: @root.to_s).map { |match| Pathname(match).cleanpath.to_s }
        matches.reject! { |match| @root.join(match).directory? }
        @errors << "boundaries.sources #{pattern} matches no file (fix or remove the pattern)" if matches.empty?
        matches
      end

      def scannable?(path, real_root)
        return false if @settings.exclude.any? { |pattern| PathPatterns.matches?(path, pattern) }

        absolute = @root.join(path)
        return unreadable(path, 'is not a readable file') unless absolute.file?

        Paths.within?(absolute.realpath, real_root) || unreadable(path, 'resolves outside the repository root')
      rescue SystemCallError => e
        unreadable(path, "cannot be read: #{e.message}")
      end

      def unreadable(path, reason)
        @errors << "#{path}: #{reason}"
        nil
      end
    end
  end
end
