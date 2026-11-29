module SteepKit
  class Error < StandardError; end

  class SourceError < Error
    def initialize(path, message)
      super("#{path}: #{message}")
    end
  end
end
