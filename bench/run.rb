require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'optparse'
require 'rbconfig'
require 'tmpdir'

module SteepKitBenchmark
  class ProcessTree
    def initialize(pid)
      @pid = pid
    end

    def peak_until(waiter)
      peak = nil
      loop do
        listing, status = Open3.capture2('/bin/ps', '-axo', 'pid=,ppid=,rss=', err: File::NULL)
        break unless status.success?

        rows = listing.lines.map { |line| line.split.map!(&:to_i) }
        break unless rows.any? { |row| row.first == @pid }

        peak = [peak.to_i, rss(rows)].max
        break if waiter.join(0.1)
      end

      peak
    end

    private

    def rss(rows)
      pids = [@pid]
      loop do
        children = rows.filter_map { |child, parent, _| child if pids.include?(parent) && !pids.include?(child) }
        break if children.empty?

        pids.concat(children)
      end

      rows.sum { |child, _, rss| pids.include?(child) ? rss : 0 }
    end
  end

  class Run
    def initialize(options, directory)
      @options = options
      @result_path = File.join(directory, 'result.json')
      @log_path = File.join(directory, 'run.log')
      @time_path = File.join(directory, 'time.log')
    end

    def call(index)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      pid = Process.spawn(*command, chdir: @options.fetch(:root), out: @log_path, err: %i[child out])
      waiter = Thread.new { Process.wait2(pid).last }
      peak = ProcessTree.new(pid).peak_until(waiter)
      status = waiter.value

      {
        run: index + 1,
        wall_s: Process.clock_gettime(Process::CLOCK_MONOTONIC) - started,
        exitstatus: status.exitstatus,
        sampled_tree_peak_kib: peak,
        resources: File.read(@time_path),
        measurements: File.exist?(@result_path) ? JSON.parse(File.read(@result_path)) : {},
        log: File.read(@log_path)
      }
    end

    private

    def command
      timing = RUBY_PLATFORM.include?('darwin') ? '-l' : '-v'
      options = @options.merge(result_path: @result_path)

      ['/usr/bin/time', timing, '-o', @time_path, RbConfig.ruby, File.join(__dir__, 'worker.rb'), JSON.generate(options)]
    end
  end

  class Runner
    def self.options(arguments)
      options = {
        mode: 'pipeline',
        runs: 3,
        cycles: 20,
        jobs: 2,
        library: File.expand_path('../lib', __dir__)
      }

      OptionParser.new do |parser|
        parser.banner = 'Usage: bundle exec ruby bench/run.rb --root /path/to/host [options]'
        parser.on('--root PATH') { |value| File.realpath(value) }
        parser.on('--mode MODE', %w[gate pipeline watch graph steep steep-full])
        parser.on('--runs N', Integer)
        parser.on('--cycles N', Integer)
        parser.on('--jobs N', Integer)
        parser.on('--library PATH') { |value| File.realpath(value) }
        parser.on('--output PATH')
        parser.on('--profile PATH') { |value| File.expand_path(value) }
      end.parse!(arguments, into: options)

      options
    end

    def initialize(options)
      @options = options
      abort('Provide --root; runs, cycles and jobs must be positive') unless valid_options?
    end

    def run
      report = {
        options: @options,
        ruby: RUBY_DESCRIPTION,
        host: revision(@options.fetch(:root)),
        library: revision(@options.fetch(:library)),
        runs: Array.new(@options.fetch(:runs)) { |index| run_once(index) }
      }
      json = JSON.pretty_generate(report)

      @options[:output] ? File.write(@options[:output], "#{json}\n") : puts(json)

      report[:runs].all? { |result| result[:exitstatus]&.zero? } ? 0 : 1
    end

    private

    def valid_options?
      @options[:root] && %i[runs cycles jobs].all? { |key| @options.fetch(key).positive? }
    end

    def revision(path)
      snapshot = File.join(path, '.steep-kit-benchmark.json')
      return JSON.parse(File.read(snapshot)) if File.file?(snapshot)

      head, = Open3.capture2('git', 'rev-parse', 'HEAD', chdir: path, err: File::NULL)
      diff, = Open3.capture2('git', 'diff', 'HEAD', '--binary', chdir: path, err: File::NULL)
      status, = Open3.capture2('git', 'status', '--porcelain', chdir: path, err: File::NULL)

      {
        head: head.strip,
        tracked_diff_sha256: Digest::SHA256.hexdigest(diff),
        changed_paths: status.lines.size
      }
    end

    def run_once(index)
      result = Dir.mktmpdir('steep-kit-benchmark-') { |directory| Run.new(@options, directory).call(index) }
      warn "#{@options[:mode]} #{index + 1}/#{@options[:runs]}: #{result[:wall_s].round(3)}s, exit #{result[:exitstatus]}"

      result
    end
  end
end

exit SteepKitBenchmark::Runner.new(SteepKitBenchmark::Runner.options(ARGV)).run if __FILE__ == $PROGRAM_NAME
