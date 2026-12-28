require 'prism'
require_relative 'erb_skeleton'
require_relative 'records'
require_relative 'walker'

module SteepKit
  module Boundaries
    # Parses one file (templates through the ERB skeleton) into a FileScan, or reports its syntax errors.
    class Scanner
      # Paths whose compact headers were anchored with the names known so far; scan them again until no name is new.
      attr_reader :deferred

      def initialize(root:, associations:)
        @root = root
        @associations = associations
        @known = Set.new
        @deferred = Set.new
      end

      def known_size
        @known.size
      end

      # [FileScan, []] or [nil, errors]
      def call(path)
        source = @root.join(path).read(encoding: 'UTF-8')
        erb = ErbSkeleton.template?(path)
        return [nil, ["#{path}: invalid UTF-8"]] if erb && !source.valid_encoding?

        result = Prism.parse(erb ? ErbSkeleton.call(source) : source)
        offset = erb ? ErbSkeleton::LINE_OFFSET : 0
        return [nil, syntax_errors(path, result, offset)] if result.failure?

        [scan(path, result.value, offset, erb), []]
      rescue ErbSkeleton::Unterminated => e
        [nil, ["#{path}:#{e.line}: syntax error: unterminated ERB tag"]]
      rescue SystemCallError, EncodingError => e
        [nil, ["#{path}: cannot read: #{e.message}"]]
      end

      private

      def scan(path, program, offset, erb)
        walker = walk(program, offset)
        walker = walk(program, offset).tap { @deferred << path } if walker.deferred?
        FileScan.new(path:, definitions: erb ? [] : walker.definitions, references: walker.references)
      end

      def walk(program, offset)
        Walker.new(known: @known, associations: @associations, line_offset: offset).tap { |walker| program.accept(walker) }
      end

      def syntax_errors(path, result, offset)
        result.errors.map { |error| "#{path}:#{[error.location.start_line - offset, 1].max}: syntax error: #{error.message}" }
      end
    end
  end
end
