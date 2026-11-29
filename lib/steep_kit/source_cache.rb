require_relative 'config'
require_relative 'patch_guard'

module SteepKit
  module SourceCache
    MODE_ENV = 'STEEP_KIT_STEEP_MODE'.freeze

    class Summary
      attr_reader :source_index, :call_counts

      def initialize(typing, editor:)
        @source_index = typing.source_index if editor
        @call_counts = typing.method_calls.each_value.with_object(Hash.new(0)) do |call, counts|
          counts[call.class] += 1
        end
      end

      def stats(target, path)
        calls = ::Steep::TypeInference::MethodCall
        ::Steep::Services::StatsCalculator::SuccessStats.new(
          target:,
          path:,
          typed_calls_count: call_counts[calls::Typed],
          untyped_calls_count: call_counts[calls::Untyped],
          error_calls_count: call_counts[calls::Error] + call_counts[calls::NoMethodError]
        )
      end
    end

    module ServicePatch
      def typecheck_source(path:, target:)
        diagnostics = super
        return diagnostics unless Config.steep_settings.compact_completed_typing

        file = source_files[path]
        return diagnostics unless file&.typing.is_a?(::Steep::Typing)

        source_files[path] = compact_source(file)
        diagnostics
      end

      private

      def compact_source(file)
        summary = Summary.new(file.typing, editor: ENV[MODE_ENV] != 'check')
        self.class::SourceFile.new(
          path: file.path,
          content: file.content,
          node: false,
          ignores: nil,
          typing: summary,
          errors: file.diagnostics
        )
      end
    end

    module StatsPatch
      def calc_stats(target, file:)
        return file.typing.stats(target, file.path) if file.typing.is_a?(Summary)

        super
      end
    end

    module CheckPatch
      def with_local_server(project, &)
        return super unless Config.steep_settings.compact_completed_typing

        previous = ENV.fetch(MODE_ENV, nil)
        ENV[MODE_ENV] = 'check'

        super
      ensure
        ENV[MODE_ENV] = previous if Config.steep_settings.compact_completed_typing
      end
    end

    def self.install!(stderr: $stderr)
      return unless defined?(::Steep::Services::TypeCheckService) &&
                    defined?(::Steep::Services::StatsCalculator) &&
                    defined?(::Steep::Drivers::Check)

      patches = [
        [::Steep::Services::TypeCheckService, ServicePatch, %i[typecheck_source source_files], 'compact_completed_typing(service)'],
        [::Steep::Services::StatsCalculator, StatsPatch, %i[calc_stats], 'compact_completed_typing(stats)'],
        [::Steep::Drivers::Check, CheckPatch, %i[with_local_server], 'compact_completed_typing(check)']
      ]
      patches.each { |target, patch, required_methods, label| PatchGuard.prepend_if_compatible?(target, patch, required_methods:, label:, stderr:) }
      nil
    end
  end
end
