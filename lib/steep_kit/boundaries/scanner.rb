require 'prism'
require_relative 'erb_skeleton'
require_relative 'public_api'
require_relative 'rbs_comments'
require_relative 'records'
require_relative 'walker'

module SteepKit
  module Boundaries
    # Parses one file (templates through the ERB skeleton) into a FileScan, or reports its syntax errors.
    class Scanner
      def initialize(root:, associations:, packages: nil)
        @root = root
        @associations = associations
        @packages = packages
        @known = Set.new
        @deferred = {}
      end

      def deferred_paths
        @deferred.keys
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

        rbs_refs = extract_rbs(path, source, result, erb)
        [scan(path, result.value, offset, rbs_refs), []]
      rescue ErbSkeleton::Unterminated => e
        [nil, ["#{path}:#{e.line}: syntax error: unterminated ERB tag"]]
      rescue SystemCallError, EncodingError => e
        [nil, ["#{path}: cannot read: #{e.message}"]]
      end

      def rescan(path)
        entry = @deferred.fetch(path)
        walker = walk(entry[:program], entry[:offset], entry[:rbs_refs])

        build_scan(path, walker)
      end

      # Seeds any remaining unanchored compact definitions as top-level once the anchored fixpoint stabilizes.
      def seed_unanchored?(scans)
        before = @known.size

        @deferred.each_key do |path|
          scans[path]&.definitions&.each do |definition|
            next if definition.singleton?

            parts = definition.fqn.split('::')
            parts.size.times { |index| @known.add(parts.first(index + 1).join('::')) }
          end
        end

        @known.size > before
      end

      private

      def extract_rbs(path, source, result, erb)
        return [] if erb

        refs = RbsComments.extract(path, source, result.comments)
        return [] if refs.empty?

        api = @packages&.public?(path) ? PublicApi.new(source, result.value) : nil
        refs.map { |ref| ref.merge(api_signature: api ? api.public_annotation?(ref) : false) }
      end

      def scan(path, program, offset, rbs_refs)
        before = @known.size
        walker = walk(program, offset, rbs_refs)

        if walker.deferred?
          @deferred[path] = { program:, offset:, rbs_refs: }
          walker = walk(program, offset, rbs_refs) if @known.size > before
        end

        build_scan(path, walker)
      end

      def walk(program, offset, rbs_refs)
        Walker.new(known: @known, associations: @associations, line_offset: offset).tap do |walker|
          program.accept(walker)
          walker.attach_rbs(rbs_refs)
        end
      end

      def build_scan(path, walker)
        FileScan.new(
          path:,
          definitions: walker.definitions,
          references: walker.references,
          requires: walker.requires
        )
      end

      def syntax_errors(path, result, offset)
        result.errors.map { |error| "#{path}:#{[error.location.start_line - offset, 1].max}: syntax error: #{error.message}" }
      end
    end
  end
end
