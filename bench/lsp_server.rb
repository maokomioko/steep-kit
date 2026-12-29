require 'json'
require 'objspace'
require_relative 'metrics'

module SteepKitBenchmark
  module MemoryProbe
    class << self
      attr_accessor :options

      def capture(role, service)
        @calls ||= Hash.new(0)

        ordinal = (@calls[role] += 1)
        return unless ((ordinal - 1) % options.fetch('sample_every')).zero?

        GC.start

        row = snapshot(role, ordinal, service)
        File.open(options.fetch('sample_path'), 'a') do |file|
          file.flock(File::LOCK_EX)
          file.puts(JSON.generate(row))
        end
      end

      private

      def snapshot(role, ordinal, service)
        environments = service.signature_services.values.map(&:latest_env)

        {
          role:,
          ordinal:,
          pid: Process.pid,
          environments: ObjectSpace.each_object(RBS::Environment).count,
          buffers: ObjectSpace.each_object(RBS::Buffer).count,
          parses: ObjectSpace.each_object(Prism::ParseResult).count,
          ruby_bytes: ObjectSpace.memsize_of_all,
          previous_environments_alive: previous_count(environments),
          typing_environments: typing_environments(service),
          current_environment_ids: environments.map(&:object_id),
          rss_kib: Metrics.rss_kib
        }
      end

      def previous_count(environments)
        @previous ||= ObjectSpace::WeakMap.new

        count = (@previous.keys - environments).size

        environments.each { |environment| @previous[environment] = true }

        count
      end

      def typing_environments(service)
        service.source_files.each_value.filter_map do |file|
          file.typing.root_context.type_env.constant_env.factory.env.object_id if file.typing.is_a?(Steep::Typing)
        end.tally
      end
    end

    module Checker
      def typecheck_progress(guid:, path:, target:, diagnostics:)
        MemoryProbe.capture('checker', service) if path.to_s == MemoryProbe.options.fetch('target')

        super
      end
    end

    module Interaction
      def handle_job(job)
        super
      ensure
        MemoryProbe.capture('interaction', service) if job.is_a?(Steep::Server::InteractionWorker::HoverJob)
      end
    end
  end
end

if __FILE__ == $PROGRAM_NAME
  options = JSON.parse(ARGV.fetch(0))
  $LOAD_PATH.unshift(options.fetch('library'))
  require 'steep'
  require 'steep/cli'
  SteepKitBenchmark::MemoryProbe.options = options
  Steep::Server::TypeCheckWorker.prepend(SteepKitBenchmark::MemoryProbe::Checker)
  Steep::Server::InteractionWorker.prepend(SteepKitBenchmark::MemoryProbe::Interaction)
  arguments = ['langserver', '--no-command-socket', '--jobs', options.fetch('jobs').to_s]
  exit Steep::CLI.new(argv: arguments, stdout: $stdout, stderr: $stderr, stdin: $stdin).run
end
