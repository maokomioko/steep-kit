require 'pathname'

module SteepKit
  # Shared containment predicates for every root guard in the tooling.
  # Expects cleaned paths (Pathname or String, the same form on both sides).
  module Paths
    def self.within?(path, root)
      path == root || path.to_s.start_with?("#{root}#{File::SEPARATOR}")
    end

    # Repo-relative form of an absolute path, nil when it lies outside root.
    def self.relative_within(path, root)
      absolute = Pathname(path)
      absolute.relative_path_from(root).to_s if within?(absolute, root)
    end
  end
end
