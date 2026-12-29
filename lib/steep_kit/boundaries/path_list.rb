module SteepKit
  module Boundaries
    # Example paths for an error message: the first few of a sorted list, with `...` when there are more.
    module PathList
      EXAMPLES = 3

      def self.call(paths)
        listed = paths.first(EXAMPLES).join(', ')
        paths.size > EXAMPLES ? "#{listed}, ..." : listed
      end
    end
  end
end
