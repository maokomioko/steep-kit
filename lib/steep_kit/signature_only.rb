require_relative 'config'
require_relative 'patch_guard'

module SteepKit
  module SignatureOnly
    def self.install!(stderr: $stderr)
      return unless defined?(::Steep::Drivers::Check)

      PatchGuard.prepend_if_compatible?(
        ::Steep::Drivers::Check,
        self,
        required_methods: %i[build_typecheck_params],
        label: 'signature_only_donors',
        stderr:
      )
      nil
    end

    def build_typecheck_params(project)
      params = super
      return params unless Config.steep_settings.signature_only_donors

      signatures, bodies = params[:inline_paths].partition do |_, path|
        group = project.group_for_inline_source_path(Pathname(path))
        group && group.code_diagnostics_config == ::Steep::Diagnostic::Ruby.silent
      end

      params[:inline_paths] = bodies
      params[:signature_paths].concat(signatures)

      params
    end
  end
end
