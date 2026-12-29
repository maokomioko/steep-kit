require 'pathname'
require_relative 'check'
require_relative 'config'
require_relative 'emit'
require_relative 'error'
require_relative 'fast'
require_relative 'generate'
require_relative 'lint_boundaries'
require_relative 'rbs_rails_regen'
require_relative 'version'
require_relative 'watch'

module SteepKit
  class CLI
    PROGRAM = 'steep-kit'.freeze

    def initialize(root: Pathname.pwd, stdout: $stdout, stderr: $stderr)
      @root = Pathname(root).expand_path
      @stdout = stdout
      @stderr = stderr
    end

    def run(argv)
      case (@command = argv.shift)
      when nil then check
      when 'generate' then generate(argv)
      when 'emit' then emit(argv)
      when 'watch' then watch(argv)
      when 'fast' then fast(argv)
      when 'rbs-rails' then rbs_rails(argv)
      when 'lint-boundaries' then lint_boundaries(argv)
      when '-v', '--version' then version
      when '-h', '--help' then help
      else error("unknown command: #{@command}")
      end
    rescue Error => e
      error(e.message)
    end

    private

    def check
      Check.new(config: Config.load(root: @root), stdout: @stdout, stderr: @stderr).run
    end

    def generate(argv)
      return usage("#{PROGRAM} generate — write projected RBS files") if help?(argv)

      reject_arguments!(argv)

      config = Config.load(root: @root)
      @stdout.puts("#{PROGRAM} generate: #{config.projected_root} #{Generate.new(config:).call}")

      0
    end

    def emit(argv)
      return usage("#{PROGRAM} emit [--out=PATH] [--check] [--include-private] — emit classic RBS from inline sources") if help?(argv)

      Emit.new(config: Config.load(root: @root), stdout: @stdout, stderr: @stderr).run(argv)
    end

    def watch(argv)
      return usage("#{PROGRAM} watch — regenerate projected RBS files on changes") if help?(argv)

      reject_arguments!(argv)
      Watch.new(config: Config.load(root: @root), stdout: @stdout, stderr: @stderr).run
      0
    end

    def fast(argv)
      return usage("#{PROGRAM} fast [--group=NAME] [-j N] [path_or_glob ...] — check Ruby bodies with --validate=skip") if help?(argv)

      config = Config.locate(root: @root) ? Config.load(root: @root) : nil
      Fast.new(root: @root, config:, stdout: @stdout, stderr: @stderr).run(argv)
    end

    def rbs_rails(argv)
      return usage("#{PROGRAM} rbs-rails [Model ...] — regenerate sig/rbs_rails from the schema via a scratch database") if help?(argv)

      reject_options!(argv)
      RbsRailsRegen.new(root: @root, models: argv).call
      0
    end

    def lint_boundaries(argv)
      return usage("#{PROGRAM} lint-boundaries — check package boundaries (dependencies, privacy, visibility) from `boundaries:`") if help?(argv)

      reject_arguments!(argv)

      config = Config.load(root: @root)
      raise Error, 'boundaries is not configured in the steep-kit config' unless config.boundaries

      LintBoundaries.new(config:, stdout: @stdout, stderr: @stderr).run
    end

    def version
      @stdout.puts("#{PROGRAM} #{VERSION}")
      0
    end

    def help?(argv)
      argv.one? && %w[-h --help].include?(argv.first)
    end

    def usage(text)
      @stdout.puts("Usage: #{text}")
      0
    end

    def reject_arguments!(argv)
      reject_options!(argv)
      raise Error, "invalid argument: #{argv.join(' ')}" if argv.any?
    end

    def reject_options!(argv)
      options = argv.select { |argument| argument.start_with?('-') }
      raise Error, "invalid option: #{options.join(' ')}" if options.any?
    end

    def help
      @stdout.puts("Usage: #{PROGRAM} [generate | emit [options] | watch | fast [options] [paths...] | rbs-rails [Model ...] | lint-boundaries]")
      @stdout.puts('  no command: run enabled gate checks (RBS collection, package boundaries, inline lint, shadowed types, record keys, projected freshness)')
      0
    end

    def error(message)
      prefix = [PROGRAM, @command].compact.join(' ')
      @stderr.puts("#{prefix}: #{message}")

      1
    end
  end
end
