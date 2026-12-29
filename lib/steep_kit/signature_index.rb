require 'pathname'
require_relative 'config'
require_relative 'patch_guard'

module SteepKit
  class SignatureIndex
    class ByPath
      def initialize(entries)
        @entries = entries.to_a
        @positions = {}
        @entries.each_with_index do |entry, position|
          path = yield entry
          next unless path

          (@positions[path] ||= []) << position
        end
      end

      def select(paths)
        positions = paths.flat_map { |path| @positions.fetch(path, []) }.sort
        positions.map { |position| @entries.fetch(position) }
      end
    end

    def self.install!(stderr: $stderr)
      return false unless defined?(::Steep::Services::SignatureService) && defined?(::RBS::Environment)

      env = PatchGuard.prepend_if_compatible?(
        ::RBS::Environment,
        EnvironmentPatch,
        required_methods: %i[add_source initialize_copy],
        label: 'index_signatures(environment)',
        stderr:
      )
      service = PatchGuard.prepend_if_compatible?(
        ::Steep::Services::SignatureService,
        ServicePatch,
        required_methods: %i[type_names const_decls global_decls],
        label: 'index_signatures(service)',
        stderr:
      )

      env && service
    end

    def initialize(environment)
      sources = [*environment.each_rbs_source, *environment.each_ruby_source]
      @sources = ByPath.new(sources) { |source| source.buffer.name }

      @constants = index_declarations(environment.constant_decls)
      @globals = index_declarations(environment.global_decls)
    end

    def type_names(paths)
      names = Set.new
      @sources.select(paths).each do |source|
        source.each_type_name { |name| names << name }
      end
      names
    end

    def constants(paths)
      @constants.select(paths).to_h
    end

    def globals(paths)
      @globals.select(paths).to_h
    end

    private

    def index_declarations(declarations)
      ByPath.new(declarations) do |_, entry|
        location = entry.decl.location
        Pathname(location.buffer.name) if location
      end
    end

    module EnvironmentPatch
      def steep_kit_signature_index
        @steep_kit_signature_index ||= SignatureIndex.new(self)
      end

      def add_source(...)
        @steep_kit_signature_index = nil

        super
      end

      def initialize_copy(...)
        super

        @steep_kit_signature_index = nil
      end
    end

    module ServicePatch
      def type_names(paths:, env:)
        return super unless Config.steep_settings.index_signatures

        env.steep_kit_signature_index.type_names(paths)
      end

      def const_decls(paths:, env:)
        return super unless Config.steep_settings.index_signatures

        env.steep_kit_signature_index.constants(paths)
      end

      def global_decls(paths:, env: latest_env)
        return super unless Config.steep_settings.index_signatures

        env.steep_kit_signature_index.globals(paths)
      end
    end
  end
end
