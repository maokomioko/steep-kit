require_relative 'config'
require_relative 'error'
require_relative 'generate'
require_relative 'paths'

module SteepKit
  # `steep-kit watch`: incrementally regenerates projected RBS files on source
  # or signature changes. Requires the host's `listen` gem.
  class Watch
    LATENCY = 0.2

    def initialize(config:, stdout: $stdout, stderr: $stderr)
      @config = config
      @stdout = stdout
      @stderr = stderr
      @generator = Generate.new(config: @config)
    end

    def run
      directories = watched_directories
      listener = build_listener(directories)
      cycle
      listener.start
      @stdout.puts("watch: watching #{directories.map { |directory| Paths.relative_within(directory, @config.root) }.join(', ')}")
      sleep
    rescue Interrupt
      # Ctrl-C is the normal way to stop; exit quietly.
    end

    def cycle(changes: nil)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      summary = @generator.call(changes:)
      @stdout.puts("watch: #{@config.projected_root} #{summary} (#{(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1)}s)")
    rescue Error, SystemCallError => e
      @stderr.puts("watch: #{e.message} (waiting for the next change)")
    end

    private

    def build_listener(directories)
      require 'listen'
      projected = @config.root.join(@config.projected_root)
      Listen.to(*directories, only: /\.(?:rb|rbs)\z/, latency: LATENCY) do |modified, added, removed|
        changes = (modified + added + removed).reject { |path| Paths.within?(path, projected) }
        cycle(changes:) unless changes.empty?
      end
    rescue LoadError
      raise Error, 'the watch command needs the `listen` gem in the host bundle'
    end

    def watched_directories
      directories = @config.signature_paths.map do |path|
        absolute = @config.root.join(path)
        raise Error, "signature path does not exist: #{path}" unless absolute.exist?

        (absolute.directory? ? absolute : absolute.dirname).to_s
      end
      signatures = @config.root.join('sig')
      signatures.mkpath
      directories << signatures.to_s
      directories.uniq
    end
  end
end
