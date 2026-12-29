require 'pathname'
require_relative '../paths'
require_relative 'records'

module SteepKit
  module Boundaries
    # Maps a literal `require` or `require_relative` to the repository files it loads. A plain `require 'x/y'` is
    # looked up the way Ruby does, under the `lib` directories: `lib` at the repository root, `<package>/lib` and
    # `<package>/<public_path>/lib` of every package. Anything else (a gem, the standard library) matches nothing.
    class RequireResolver
      def initialize(root:, packages:, host:, public_path:)
        @root = root
        @real_root = root.realpath
        @packages = packages
        @host = host
        @load_roots = ['lib', *packages.names.flat_map { |name| ["#{name}/lib", "#{name}/#{public_path}/lib"] }].freeze
        @existing = {}
      end

      # The repository paths the require reaches, usually none or one.
      def call(path, requirement)
        target = requirement[:target]
        return relative(path, target) if requirement[:kind] == :require_relative

        plain(target)
      end

      private

      def relative(path, target)
        clean = repository_path(Pathname(path).dirname.join(target))
        return [] unless clean

        candidates = clean.end_with?('.rb') ? [clean] : [clean, "#{clean}.rb"]
        Array(candidates.filter_map { |candidate| existing(candidate) }.first)
      end

      def plain(target)
        return [] if target.start_with?(File::SEPARATOR, '.') || target.split(File::SEPARATOR).include?('..')

        file = target.end_with?('.rb') ? target : "#{target}.rb"
        found = @load_roots.filter_map { |load_root| existing(Pathname(load_root).join(file).cleanpath.to_s) }

        found.uniq.select { |candidate| reachable?(candidate) }
      end

      # A host file counts only when it lies in a configured host directory.
      def reachable?(candidate)
        @packages.owner(candidate) != HOST || @host.any? { |directory| Paths.within?(candidate, directory) }
      end

      def repository_path(pathname)
        clean = pathname.cleanpath.to_s
        clean unless clean == '.' || clean == '..' || clean.start_with?("..#{File::SEPARATOR}", File::SEPARATOR)
      end

      def existing(candidate)
        return @existing[candidate] if @existing.key?(candidate)

        @existing[candidate] = file_inside_root?(candidate) ? candidate : nil
      end

      def file_inside_root?(candidate)
        full = @root.join(candidate)
        full.file? && Paths.within?(full.realpath, @real_root)
      rescue SystemCallError
        false
      end
    end
  end
end
