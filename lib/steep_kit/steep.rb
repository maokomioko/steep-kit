# Steepfile entry point: `require 'steep_kit/steep'` followed by
# `SteepKit::Steep.setup(root: __dir__)` pins UTF-8, loads config, installs
# conventions, and applies only the enabled RBS and Steep runtime patches.
Encoding.default_external = Encoding::UTF_8

require_relative 'alias_skip'
require_relative 'concern_class_methods'
require_relative 'concern_class_methods/steep_patch'
require_relative 'config'
require_relative 'constant_literal_inference'
require_relative 'dynamic_superclasses'
require_relative 'extend_self'
require_relative 'mixin_inference'
require_relative 'implicit_namespaces'
require_relative 'signature_index'
require_relative 'signature_only'
require_relative 'source_cache'
require_relative 'type_name_resolver'
require_relative 'value_classes'

module SteepKit
  module Steep
    def self.setup(root:, path: nil, stderr: $stderr)
      Encoding.default_external = Encoding::UTF_8

      config = Config.load(root:, path:)
      install_patches!(config.steep, stderr:)
      config
    end

    def self.install_patches!(settings = Config.steep_settings, stderr: $stderr)
      SignatureOnly.install!(stderr:) if settings.signature_only_donors
      if settings.index_signatures
        TypeNameResolver.install!(stderr:)
        SignatureIndex.install!(stderr:)
      end
      SourceCache.install!(stderr:) if settings.compact_completed_typing
      ConcernClassMethods::SteepPatch.install!(stderr:) if settings.concern_class_methods
    end
  end
end
