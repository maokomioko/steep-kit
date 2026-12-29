require_relative '../concern_class_methods'
require_relative '../patch_guard'

module SteepKit
  module ConcernClassMethods
    # Steep TypeConstruction patch: evaluates `class_methods do ... end` inside
    # a Ruby ActiveSupport::Concern module in the nested `ClassMethods` module
    # context so checked concern files typecheck their class_methods bodies
    # without UndeclaredMethodDefinition or NoMethod false positives.
    module SteepPatch
      REQUIRED_METHODS = %i[synthesize with_module_constr add_typing module_context checker typing].freeze

      def self.install!(stderr: $stderr)
        return unless defined?(::Steep::TypeConstruction)

        PatchGuard.prepend_if_compatible?(
          ::Steep::TypeConstruction,
          self,
          required_methods: REQUIRED_METHODS,
          label: 'concern_class_methods',
          stderr:
        )
        nil
      end

      def synthesize(node, hint: nil, condition: false)
        if Config.steep_settings.concern_class_methods && node.type == :block && (class_methods_name = concern_class_methods_target(node))
          return synthesize_concern_class_methods(node, class_methods_name)
        end

        super
      end

      private

      def concern_class_methods_target(node)
        send_node, args_node, = node.children
        return unless send_node.type == :send && send_node.children == [nil, :class_methods] && args_node.children.empty?

        owner = module_context&.class_name or return

        env = checker.factory.definition_builder.env
        return unless concern_module?(env, owner)

        target = RBS::TypeName[owner.to_namespace, :ClassMethods]
        target if env.module_entry(target)
      end

      def concern_module?(env, owner)
        entry = env.module_entry(owner) or return false
        entry.each_decl.any? { |decl| decl.members.any? { |member| concern_extend_member?(member) } }
      end

      def concern_extend_member?(member)
        name = case member
               when RBS::AST::Members::Extend then member.name
               when RBS::AST::Ruby::Members::ExtendMember then member.module_name
               end

        name && ConcernClassMethods::CONCERN_TYPE_NAMES.include?(name)
      end

      def synthesize_concern_class_methods(node, class_methods_name)
        send_node, _, body_node = node.children
        with_module_constr(node, class_methods_name) do |constructor|
          constructor.typing.cursor_context.set_node_context(node, constructor.context)
          constructor.typing.cursor_context.set_body_context(node, constructor.context)
          constructor.synthesize(body_node) if body_node
        end
        add_typing(send_node, type: ::Steep::AST::Builtin.any_type)

        add_typing(node, type: ::Steep::AST::Builtin.any_type)
      end
    end
  end
end
