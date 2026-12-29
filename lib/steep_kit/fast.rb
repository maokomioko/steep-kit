require 'optparse'
require 'pathname'
require_relative 'config'
require_relative 'error'

module SteepKit
  # `steep-kit fast [--group=NAME] [-j N] [path_or_glob ...]`:
  # Runs `steep check --no-daemon --validate=skip` with strict file/glob
  # validation so directory paths or empty globs fail loudly instead of
  # succeeding with zero checked files.
  class Fast
    class InvalidPaths < StandardError; end

    module CheckedPaths
      def run
        return super unless Fast.active?

        super
      rescue InvalidPaths => e
        stderr.puts("steep-kit fast: #{e.message}")
        1
      end

      def build_typecheck_params(project)
        return super unless Fast.active?

        command_line_patterns.replace(command_line_patterns.flat_map { |pattern| expand_path(project, pattern) })

        params = super
        raise InvalidPaths, 'no Ruby bodies selected for checking; use `steep check` for signatures' if params.values_at(:code_paths, :inline_paths).all?(&:empty?)

        params
      end

      private

      def expand_path(project, pattern)
        path = project.absolute_path(Pathname(pattern))
        raise InvalidPaths, "#{pattern} is a directory; use a file or a quoted glob such as '#{pattern}/**/*.rb'" if path.directory?

        files = Dir.glob(path.to_s).select { |match| File.file?(match) }
        raise InvalidPaths, "#{pattern} selects no files" if files.empty?

        files
      end
    end

    def self.active?
      Thread.current[:steep_kit_fast_active] == true
    end

    def self.with_active
      previous = Thread.current[:steep_kit_fast_active]

      Thread.current[:steep_kit_fast_active] = true

      yield
    ensure
      Thread.current[:steep_kit_fast_active] = previous
    end

    def initialize(root:, config: nil, stdout: $stdout, stderr: $stderr, cli_runner: nil)
      @root = Pathname(root).expand_path
      @config = config
      @stdout = stdout
      @stderr = stderr
      @cli_runner = cli_runner
    end

    def run(argv)
      options, patterns = parse_options(argv)
      arguments = build_arguments(options, patterns)
      return @cli_runner.call(arguments) if @cli_runner

      load_steep!
      Fast.with_active do
        Dir.chdir(@root.to_s) do
          ::Steep::CLI.new(argv: arguments, stdout: @stdout, stderr: @stderr, stdin: $stdin).run
        end
      end
    end

    private

    def parse_options(argv)
      options = {
        group: @config&.steep&.fast_group,
        jobs: ENV.fetch('STEEP_JOBS', '2')
      }
      remaining = argv.dup
      parser = OptionParser.new do |opts|
        opts.on('-g', '--group=NAME') { |value| options[:group] = value }
        opts.on('-j', '--jobs=COUNT') { |value| options[:jobs] = value }
      end

      parser.parse!(remaining)
      [options, remaining]
    rescue OptionParser::ParseError => e
      raise Error, e.message
    end

    def build_arguments(options, patterns)
      arguments = ['check', '--no-daemon', '--validate=skip', '-j', options[:jobs].to_s]
      arguments << "--group=#{options[:group]}" if options[:group] && !options[:group].empty?
      arguments.concat(patterns)
    end

    def load_steep!
      require 'steep'
      require 'steep/cli'
      require_relative 'steep'
      ::Steep::Drivers::Check.prepend(CheckedPaths) unless ::Steep::Drivers::Check.ancestors.include?(CheckedPaths)
    rescue LoadError
      raise Error, 'the fast command needs the `steep` gem in the host bundle'
    end
  end
end
