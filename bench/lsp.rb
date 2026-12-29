require 'digest'
require 'io/wait'
require 'json'
require 'open3'
require 'optparse'
require 'pathname'
require 'rbconfig'
require 'uri'

module SteepKitBenchmark
  class Connection
    attr_reader :diagnostics

    def initialize(input, output, timeout)
      @input = input
      @output = output
      @timeout = timeout
      @sequence = 0
      @diagnostics = {}
    end

    def notify(method, params = nil)
      write(method:, params:)
    end

    def request(method, params = nil)
      id = (@sequence += 1)
      write(id:, method:, params:)
      loop do
        message = receive
        return message['result'] if message['id'] == id && !message.key?('method')
      end
    end

    def wait_progress
      token = nil
      loop do
        message = receive
        next unless message['method'] == '$/progress'

        params = message.fetch('params')
        kind = params.fetch('value').fetch('kind')
        token ||= params.fetch('token') if kind == 'begin'
        return if kind == 'end' && params['token'] == token
      end
    end

    private

    def write(message)
      envelope = {
        jsonrpc: '2.0',
        **message
      }
      content = JSON.generate(envelope)

      @input.write("Content-Length: #{content.bytesize}\r\n\r\n#{content}")

      @input.flush
    end

    def receive
      raise 'Timed out waiting for the language server' unless @output.wait_readable(@timeout)

      headers = []
      headers << @output.readline.strip until headers.last == ''

      length = headers.find { |line| line.start_with?('Content-Length:') }.split.last.to_i
      message = JSON.parse(@output.read(length))

      handle(message)

      message
    end

    def handle(message)
      raise message.fetch('error').inspect if message.key?('error')

      write(id: message['id'], result: nil) if message.key?('id') && message.key?('method')
      case message['method']
      when 'textDocument/publishDiagnostics'
        params = message.fetch('params')
        @diagnostics[params.fetch('uri')] = params.fetch('diagnostics')
      when 'window/showMessage'
        raise message.fetch('params').fetch('message') if message.dig('params', 'type') == 1
      end
    end
  end

  class LanguageServer
    def initialize(options, log_path)
      @options = options
      @log_path = log_path
    end

    def open
      Open3.popen3(*command, chdir: @options.fetch(:root), pgroup: true) do |input, output, error, waiter|
        @waiter = waiter
        @error_reader = Thread.new { File.open(@log_path, 'w') { |file| IO.copy_stream(error, file) } }
        connection = Connection.new(input, output, @options.fetch(:timeout))
        yield connection
        finish(connection)
      ensure
        cleanup
      end
    end

    private

    def command
      [RbConfig.ruby, File.join(__dir__, 'lsp_server.rb'), JSON.generate(@options)]
    end

    def finish(connection)
      connection.request('shutdown')
      connection.notify('exit')

      raise 'Language server exited unsuccessfully' unless @waiter.value.success?

      @error_reader.join
    end

    def cleanup
      stop if @waiter.alive?
      @error_reader&.join
    end

    def stop
      Process.kill('TERM', -@waiter.pid)
      Process.kill('KILL', -@waiter.pid) unless @waiter.join(5)
    rescue Errno::ESRCH
      nil
    end
  end

  class LspBenchmark
    def self.options(arguments)
      options = {
        library: File.expand_path('../lib', __dir__),
        cycles: 100,
        jobs: 1,
        sample_every: 10,
        timeout: 180
      }

      OptionParser.new do |parser|
        parser.on('--root PATH') { |path| File.realpath(path) }
        parser.on('--library PATH') { |path| File.realpath(path) }
        parser.on('--file PATH')
        parser.on('--cycles N', Integer)
        parser.on('--sample_every N', '--sample-every N', Integer)
        parser.on('--jobs N', Integer)
        parser.on('--output PATH') { |path| File.expand_path(path) }
      end.parse!(arguments, into: options)

      options
    end

    def initialize(options)
      @options = options
      abort('Provide --root and --output; counts must be positive') unless valid_options?

      configure_source
    end

    def run
      Pathname(@options.fetch(:output)).dirname.mkpath

      audit = @options.fetch(:output).sub(/\.json\z/, '')
      @options[:sample_path] = "#{audit}.memory.jsonl"

      @options[:target] = @path.to_s
      File.write(@options[:sample_path], '')
      LanguageServer.new(@options, "#{audit}.stderr.log").open { |connection| session(connection) }
      save_report
    end

    private

    def valid_options?
      @options[:root] && @options[:output] && %i[cycles jobs sample_every].all? { |key| @options[key].positive? }
    end

    def configure_source
      $LOAD_PATH.unshift(@options.fetch(:library))
      require 'steep_kit'

      root = Pathname(@options.fetch(:root))
      config = SteepKit::Config.load(root:)
      relative = @options[:file] || SteepKit::SourceFiles.new(root:).expand(config.checked_paths).first

      @path = root.join(relative).expand_path
      abort('The edited source must be inside the root') unless SteepKit::Paths.within?(@path, root)

      @original = @path.read(encoding: 'UTF-8')
      @uri = "file://#{URI::DEFAULT_PARSER.escape(@path.to_s)}"
    end

    def session(connection)
      root_uri = "file://#{URI::DEFAULT_PARSER.escape(@options[:root])}"
      params = {
        processId: Process.pid,
        rootUri: root_uri,
        capabilities: { window: { workDoneProgress: true } }
      }

      connection.request('initialize', params)

      connection.wait_progress
      connection.notify('initialized', {})

      started = monotonic
      document = {
        uri: @uri,
        languageId: 'ruby',
        version: 1,
        text: @original
      }
      params = { textDocument: document }

      connection.notify('textDocument/didOpen', params)

      connection.wait_progress
      hover(connection)
      @warmup = monotonic - started
      @before = diagnostic_digest(connection)
      @latencies = Array.new(@options.fetch(:cycles)) { |index| edit(connection, index) }
      @after = diagnostic_digest(connection)
    end

    def edit(connection, index)
      started = monotonic
      text = "#{@original}\n# benchmark edit #{index % 2}\n"
      document = {
        uri: @uri,
        version: index + 2
      }
      params = {
        textDocument: document,
        contentChanges: [{ text: }]
      }

      connection.notify('textDocument/didChange', params)

      connection.wait_progress
      hover(connection)
      warn "LSP: #{index + 1}/#{@options[:cycles]} edits" if ((index + 1) % @options[:sample_every]).zero?

      monotonic - started
    end

    def hover(connection)
      params = {
        textDocument: { uri: @uri },
        position: {
          line: 0,
          character: 0
        }
      }

      connection.request('textDocument/hover', params)
    end

    def diagnostic_digest(connection)
      Digest::SHA256.hexdigest(JSON.generate(connection.diagnostics.fetch(@uri, [])))
    end

    def monotonic
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def save_report
      memory = File.readlines(@options.fetch(:sample_path)).map { |line| JSON.parse(line) }
      report = {
        options: @options,
        ruby: RUBY_DESCRIPTION,
        warmup_s: @warmup,
        cycle_s: @latencies,
        memory:,
        diagnostics_before_sha256: @before,
        diagnostics_after_sha256: @after
      }

      File.write(@options.fetch(:output), "#{JSON.pretty_generate(report)}\n")
    end
  end
end

SteepKitBenchmark::LspBenchmark.new(SteepKitBenchmark::LspBenchmark.options(ARGV)).run if __FILE__ == $PROGRAM_NAME
