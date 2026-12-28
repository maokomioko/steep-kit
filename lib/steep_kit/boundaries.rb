require_relative 'boundaries/analyzer'

module SteepKit
  module Boundaries
    # Analysis of the configured `boundaries:` section; inspect `errors`, `violations` and `references` on the result.
    def self.analyze(config)
      settings = config.boundaries or raise Error, 'boundaries is not configured'
      Analyzer.new(root: config.root, settings:).call
    end
  end
end
