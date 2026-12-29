require_relative 'config'
require_relative 'patch_guard'

module SteepKit
  module TypeNameResolver
    def self.install!(stderr: $stderr)
      return false unless defined?(::Steep::Signature::Validator) && defined?(::Steep::AST::Node::TypeAssertion)

      validator = PatchGuard.prepend_if_compatible?(
        ::Steep::Signature::Validator,
        ValidatorPatch,
        required_methods: %i[type_name_resolver factory],
        label: 'index_signatures(validator)',
        stderr:
      )
      assertion = PatchGuard.prepend_if_compatible?(
        ::Steep::AST::Node::TypeAssertion,
        TypeAssertionPatch,
        required_methods: %i[rbs_type type_location],
        label: 'index_signatures(type_assertion)',
        stderr:
      )

      validator && assertion
    end

    module ValidatorPatch
      def type_name_resolver
        return super unless Config.steep_settings.index_signatures

        factory.type_name_resolver
      end
    end

    module TypeAssertionPatch
      def rbs_type(context, subtyping, type_vars)
        return super unless Config.steep_settings.index_signatures

        type = RBS::Parser.parse_type(
          type_location.buffer,
          range: type_location.range,
          variables: type_vars,
          require_eof: true
        )
        return unless type

        resolver = subtyping.factory.type_name_resolver
        type.map_type_name { |name| resolver.resolve(name, context:) || name.absolute! }
      end
    end
  end
end
