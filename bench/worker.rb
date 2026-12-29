require 'digest'
require 'fileutils'
require 'json'
require 'objspace'
require 'pathname'
require 'tmpdir'
require_relative 'metrics'

module SteepKitBenchmark
  class Worker
    def initialize(options)
      @options = options
      $LOAD_PATH.unshift(options.fetch('library'))
      if options.fetch('mode').start_with?('steep')
        require 'steep'
        require 'steep/cli'
      end
      require 'steep_kit'
      Encoding.default_external = Encoding::UTF_8
      @root = Pathname(options.fetch('root'))
      @config = SteepKit::Config.load(root: @root)
      @rows = []
    end

    def run
      status = public_send(@options.fetch('mode').tr('-', '_'))

      save_report

      @rows.any? { |row| row[:result] == :failed } ? 1 : status
    end

    def gate
      measure('gate') { SteepKit::Check.new(config: @config).run }
    end

    def pipeline
      collection = measure('collection') { SteepKit::RbsCollection.new(root: @root).run }
      project = pipeline_project
      inline = measure('inline') { SteepKit::LintInline.new.run(project.analyses) }
      constants = measure('constants') { SteepKit::LintConstantAccess.new(config: @config).run(project.analyses) }
      projection = measure('projection') { SteepKit::ProjectTypes.new(config: @config).call(project:, check: true) }

      memory('pipeline')

      statuses = [collection, inline, constants, projection]
      statuses.all? { |status| successful?(status) } ? 0 : 1
    end

    def graph
      @options.fetch('cycles').times do |cycle|
        measure("graph/#{cycle}") do
          SteepKit::WorkspaceGraph.build(@root)
          nil
        end
        memory("graph/#{cycle}")
      end
      0
    end

    def watch
      Dir.mktmpdir('steep-kit-watch-') { |directory| run_watch_benchmark(Pathname(directory)) }
      0
    end

    def steep
      group = @config.steep.fast_group
      arguments = ['--validate=skip']

      arguments.unshift("--group=#{group}") if group
      run_steep(arguments)
    end

    def steep_full
      run_steep([])
    end

    private

    def save_report
      directory = File.dirname(@options.fetch('result_path'))
      report = {
        rows: @rows,
        workers: Dir.glob(File.join(directory, 'worker-*.json')).map { |path| JSON.parse(File.read(path)) },
        ruby: RUBY_DESCRIPTION,
        versions: %w[rbs prism rubydex].to_h { |name| [name, Gem.loaded_specs.fetch(name).version.to_s] }
      }

      File.write(@options.fetch('result_path'), JSON.generate(report))
    end

    def pipeline_project
      analyses = measure('sources') { SteepKit::SourceFiles.new(root: @root).analyses(@config.signature_paths) }
      @rows << { sources: analyses.size }

      kinds = measure('signature_kinds') { SteepKit::SignatureKinds.new(root: @root, projected_root: @config.projected_root).call }

      SteepKit::Project.new(analyses, signature_kinds: kinds)
    end

    def successful?(status)
      return false if status == :failed

      !status.is_a?(Integer) || status.zero?
    end

    def run_steep(arguments)
      install_worker_metrics

      argv = ['check', '--no-daemon', '-j', @options.fetch('jobs').to_s, *arguments]
      measure('steep') { Steep::CLI.new(argv:, stdout: $stdout, stderr: $stderr, stdin: $stdin).run }
    end

    def install_worker_metrics
      profile = @options['profile']
      require 'stackprof' if profile
      FileUtils.mkdir_p(profile) if profile

      directory = File.dirname(@options.fetch('result_path'))
      Steep::Server::TypeCheckWorker.prepend(worker_metrics(directory, profile))
    end

    def worker_metrics(directory, profile)
      Module.new do
        define_method(:run) do
          metrics = ::SteepKitBenchmark::Metrics.new
          if profile
            StackProf.run(mode: :cpu, interval: 1000, raw: true, out: File.join(profile, "steep-#{Process.pid}.dump")) { super() }
          else
            super()
          end
        ensure
          File.write(File.join(directory, "worker-#{Process.pid}.json"), JSON.generate(metrics.to_h.merge(pid: Process.pid)))
        end
      end
    end

    def run_watch_benchmark(root)
      copy_watch_sources(root)

      config = SteepKit::Config.load(root:)
      paths = SteepKit::SourceFiles.new(root:).expand(config.signature_paths)
      generator = SteepKit::Generate.new(config:)

      measure('watch/cold') { generator.call }

      path = root.join(paths.first)
      original = path.binread

      watch_cycles(generator, path, original, edit: false)
      watch_cycles(generator, path, original, edit: true)

      @rows << { cached_sources: paths.size, projected_sha256: projected_digest(root, config.projected_root) }
    end

    def watch_cycles(generator, path, original, edit:)
      @options.fetch('cycles').times do |cycle|
        path.binwrite("#{original}\n# benchmark edit #{cycle}\n") if edit
        label = "watch/#{edit ? 'edit' : 'noop'}/#{cycle}"
        changes = edit ? [path.to_s] : []
        measure(label) { generator.call(changes:) }
        memory(label)
      end
    end

    def copy_watch_sources(root)
      [*@config.signature_paths, 'sig', @config.config_path].compact.each do |relative|
        source = @root.join(relative)
        next unless source.exist?

        destination = root.join(relative)
        FileUtils.mkdir_p(destination.dirname)
        FileUtils.cp_r(source, destination)
      end
    end

    def projected_digest(root, projected_root)
      digest = Digest::SHA256.new
      root.join(projected_root).glob('**/*.rbs').sort.each do |path|
        digest << path.relative_path_from(root).to_s << "\0" << path.binread << "\0"
      end

      digest.hexdigest
    end

    def measure(name)
      metrics = Metrics.new
      result = yield
    rescue SteepKit::Error => e
      warn e.message
      result = :failed
    ensure
      @rows << metrics.to_h.merge(stage: name, result: result.is_a?(Integer) || result == :failed ? result : nil)
    end

    def memory(label)
      GC.start
      @rows << {
        memory_after: label,
        heap_live_slots: GC.stat[:heap_live_slots],
        ruby_bytes: ObjectSpace.memsize_of_all,
        buffers: ObjectSpace.each_object(RBS::Buffer).count,
        analyses: ObjectSpace.each_object(SteepKit::SourceAnalysis).count,
        graphs: ObjectSpace.each_object(Rubydex::Graph).count,
        rss_kib: Metrics.rss_kib
      }
    end
  end
end

exit SteepKitBenchmark::Worker.new(JSON.parse(ARGV.fetch(0))).run if __FILE__ == $PROGRAM_NAME
