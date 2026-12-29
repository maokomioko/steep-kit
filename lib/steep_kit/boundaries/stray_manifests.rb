module SteepKit
  module Boundaries
    # A `package.yml` the engine would silently ignore: one at the repository root, or in a directory above a scanned
    # file that no `boundaries.packages` pattern matched. Its dependencies and visibility would not be honoured.
    class StrayManifests
      MANIFEST = 'package.yml'.freeze

      def initialize(root:, packages:, sources:)
        @root_str = root.to_s
        @packages = packages.names.to_set
        @sources = sources
      end

      def errors
        strays = ['.', *@sources.directories].reject { |directory| @packages.include?(directory) }.select { |directory| manifest?(directory) }
        strays.map { |directory| [manifest_path(directory), directory] }.sort.map { |path, directory| error(path, directory) }
      end

      private

      def manifest_path(directory)
        directory == '.' ? MANIFEST : File.join(directory, MANIFEST)
      end

      def manifest?(directory)
        stat = File.lstat(File.join(@root_str, manifest_path(directory)))
        stat.file? || stat.symlink?
      rescue SystemCallError
        false
      end

      def error(path, directory)
        return "#{path}: the repository root is the host, not a package (a Packwerk leftover?); delete the file" if directory == '.'

        "#{path}: #{directory} is not matched by boundaries.packages; delete the file, add a pattern that matches it, or exclude the files below it"
      end
    end
  end
end
