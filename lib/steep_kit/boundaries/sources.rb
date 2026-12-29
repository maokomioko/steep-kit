require_relative 'discovery'
require_relative 'path_list'
require_relative 'scanned_directories'

module SteepKit
  module Boundaries
    # The files scanned for constant references, found through `boundaries.sources`. What each matched file is comes
    # from FileKinds: Ruby and ERB are scanned, an extensionless or extensioned file whose shebang names a foreign
    # interpreter is left out (and counted), and any other extension is an error, one per extension, so no template
    # language or data file is skipped by accident.
    class Sources
      LABEL = 'boundaries.sources'.freeze

      attr_reader :errors, :files, :left_out, :directories

      def initialize(root:, settings:, kinds:)
        @root_str = root.to_s
        @patterns = settings.sources
        @kinds = kinds
        @discovery = Discovery.new(root:, label: LABEL, exclude: settings.exclude)
        @errors = []
        @files = [].freeze
        @left_out = [].freeze
        @directories = Set.new.freeze
      end

      def call
        found = @discovery.files(@patterns)

        @errors.concat(@discovery.errors)

        kinds = found.group_by { |path| kind(path) }

        @files = (kinds.fetch(:ruby, []) + kinds.fetch(:erb, [])).sort.freeze
        @left_out = kinds.fetch(:left_out, []).freeze
        @directories = ScannedDirectories.call(@files)
        @errors.concat(extension_errors(kinds.fetch(:other, [])))
        self
      end

      # Every path a pattern matched that `exclude` did not remove, whatever became of it.
      def matched
        @discovery.matched
      end

      # Whether `boundaries.exclude` removes the path.
      def excluded?(path)
        @discovery.excluded?(path)
      end

      private

      def kind(path)
        @kinds.kind(path) { first_line(path) }
      rescue SystemCallError => e
        @errors << "#{path}: cannot be read: #{e.message}"
        :unreadable
      end

      def first_line(path)
        File.open(File.join(@root_str, path), 'rb') { |file| file.gets("\n", FileKinds::SHEBANG_BYTES) }
      end

      def extension_errors(paths)
        paths.group_by { |path| File.extname(path) }.sort.map { |extension, group| extension_error(extension, group) }
      end

      def extension_error(extension, paths)
        count = paths.size == 1 ? '1 file' : "#{paths.size} files"

        "#{LABEL} matched #{count} with extension #{extension}, which is not read as Ruby (#{PathList.call(paths)}): " \
          'narrow the pattern, extend boundaries.exclude, or list the extension in boundaries.ruby_extensions if it is Ruby'
      end
    end
  end
end
