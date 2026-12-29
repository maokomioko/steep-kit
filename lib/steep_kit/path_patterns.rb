require 'pathname'
require_relative 'error'
require_relative 'paths'

module SteepKit
  # Expands literal and glob config entries, resolves exclusions, and collapses
  # overlapping watch roots cleanly for Packwerk/Hanami layouts.
  module PathPatterns
    extend self

    GLOB = /[*?\[{]/

    def glob?(pattern)
      pattern.match?(GLOB)
    end

    def expand(root, patterns, exclude: [])
      real_root = root.realpath
      excluded = expand_list(root, real_root, exclude, require_ruby: false)
      expanded = expand_list(root, real_root, patterns, require_ruby: true)

      expanded.reject { |path| excluded?(path, excluded) }.uniq.freeze
    end

    def expand_exclusions(root, patterns)
      expand_list(root, root.realpath, patterns, require_ruby: false).uniq.freeze
    end

    def excluded?(path, exclusions)
      exclusions.any? { |exclusion| matches?(path, exclusion) }
    end

    def matches?(path, pattern)
      return Paths.within?(path, pattern) unless glob?(pattern)

      flags = File::FNM_PATHNAME | File::FNM_EXTGLOB
      File.fnmatch?(pattern, path, flags) || File.fnmatch?("#{pattern}/**/*", path, flags)
    end

    def watch_roots(root, patterns)
      directories = patterns.filter_map { |pattern| watch_root_for(root, pattern) }
      collapse_directories(directories)
    end

    def collapse_directories(directories)
      unique = directories.map { |dir| Pathname(dir).cleanpath }.uniq
      unique.reject { |dir| unique.any? { |other| other != dir && Paths.within?(dir, other) } }.map(&:to_s)
    end

    private

    def expand_list(root, real_root, patterns, require_ruby:)
      patterns.flat_map do |pattern|
        glob?(pattern) ? expand_glob(root, real_root, pattern, require_ruby:) : [pattern]
      end
    end

    def expand_glob(root, real_root, pattern, require_ruby:)
      Dir.glob(pattern, base: root.to_s).sort.filter_map do |match|
        clean = Pathname(match).cleanpath.to_s
        candidate = root.join(clean)
        next unless inside_root?(candidate, real_root)
        next if require_ruby && !ruby_source_entry?(candidate)

        clean.freeze
      end
    end

    def inside_root?(candidate, real_root)
      candidate.exist? && Paths.within?(candidate.realpath, real_root)
    rescue SystemCallError
      false
    end

    def ruby_source_entry?(candidate)
      return candidate.extname == '.rb' if candidate.file?

      candidate.directory? && candidate.glob('**/*.rb').any?(&:file?)
    end

    def watch_root_for(root, pattern)
      if glob?(pattern)
        prefix = static_prefix(pattern)
        candidate = prefix.empty? ? root : root.join(prefix)
        return candidate if candidate.directory?

        return nil
      end

      absolute = root.join(pattern)
      raise Error, "signature path does not exist: #{pattern}" unless absolute.exist?

      absolute.directory? ? absolute : absolute.dirname
    end

    def static_prefix(pattern)
      parts = pattern.split(File::SEPARATOR)
      parts.take_while { |part| !glob?(part) }.join(File::SEPARATOR)
    end
  end
end
