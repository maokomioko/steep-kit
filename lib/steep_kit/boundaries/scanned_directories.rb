module SteepKit
  module Boundaries
    # Every directory above a scanned file, except the repository root: where a manifest or a link can matter.
    module ScannedDirectories
      def self.call(files)
        directories = Set.new

        files.each do |path|
          directory = File.dirname(path)
          directory = File.dirname(directory) while directory != '.' && directories.add?(directory)
        end

        directories.freeze
      end
    end
  end
end
