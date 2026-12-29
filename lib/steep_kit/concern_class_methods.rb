require 'prism'
require 'rbs'
require_relative 'config'
require_relative 'literal_inference'
require_relative 'rbs_builder'
require_relative 'value_classes'

module SteepKit
  # Supports `ActiveSupport::Concern` in inline RBS in two ways:
  # 1. Routes `class_methods do ... end` blocks into a nested `ClassMethods`
  #    module declaration instead of filing them on the instance side.
  # 2. Indexes Ruby-declared `ActiveSupport::Concern` modules (including
  #    transitive concern dependencies) so MixinInference automatically emits
  #    `extend ::<Concern>::ClassMethods` on non-concern includers.
  module ConcernClassMethods
    CONCERN_NAMES = %w[ActiveSupport::Concern ::ActiveSupport::Concern].freeze
    CONCERN_TYPE_NAMES = CONCERN_NAMES.to_set { |name| RBS::TypeName.parse(name) }.freeze
    CLASS_METHODS_NAME = RBS::TypeName.parse('ClassMethods').freeze

    class LocationRef
      attr_reader :location

      def initialize(location)
        @location = location
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && location == other.location
      end
      alias eql? ==

      def hash
        [self.class, location].hash
      end
    end

    class SyntheticModuleNode
      attr_reader :call_node

      def initialize(call_node)
        @call_node = call_node
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && call_node == other.call_node
      end
      alias eql? ==

      def hash
        [self.class, call_node].hash
      end

      def location = call_node.location
      def constant_path = LocationRef.new(call_node.message_loc || call_node.location)
      def child_nodes = [call_node.block.body].compact
      def compact_child_nodes = child_nodes
      def each_child_node(&) = child_nodes.each(&)
    end

    # Index of Ruby-declared ActiveSupport::Concern modules in an RBS::Environment
    # and the ClassMethods modules each concern (transitively) supplies.
    class Index
      attr_reader :leaves

      def self.empty
        @empty ||= new({}, Set.new)
      end

      def self.build(environment, resolver)
        concerns = discover_concerns(environment, resolver)
        return empty if concerns.empty?

        extensions = resolve_extensions(concerns, environment, resolver)
        new(extensions, concerns)
      end

      def initialize(extensions, concerns)
        @extensions = extensions
        @concerns = concerns
        @leaves = extensions.keys.to_set(&:name)
      end

      def concern?(type_name)
        @concerns.include?(type_name)
      end

      def matched?(owner_name, members)
        return false if @extensions.empty? || concern?(owner_name)

        included_concerns(members).any?
      end

      def extensions_for(owner_name, members, existing: [])
        return [] if @extensions.empty? || concern?(owner_name)

        already = extended_names(members) | existing.grep(RBS::AST::Members::Extend).to_set(&:name)
        included_concerns(members).flat_map { |name| @extensions.fetch(name) }.uniq.reject { |ext| already.include?(ext) }
          .map { |ext| RbsBuilder.extend_member(ext) }
      end

      class << self
        private

        def discover_concerns(environment, resolver)
          environment.class_decls.each_with_object(Set.new) do |(name, entry), set|
            next unless ruby_module?(entry) && extends_concern?(entry, resolver)

            set << name
          end
        end

        def resolve_extensions(concerns, environment, resolver)
          deps = concerns.to_h { |name| [name, direct_concern_includes(environment.class_decls[name], concerns, resolver)] }
          own = concerns.to_h { |name| [name, class_methods_module(environment, name)] }

          concerns.each_with_object({}) do |name, map|
            expanded = expand_extensions(name, deps, own)
            map[name] = expanded if expanded.any?
          end
        end

        def expand_extensions(root, deps, own)
          queue = [root]
          visited = Set.new([root])
          result = []

          while (current = queue.shift)
            result << own[current] if own[current]
            deps.fetch(current, []).each { |dep| queue << dep if visited.add?(dep) }
          end
          result
        end

        def ruby_module?(entry)
          entry.is_a?(RBS::Environment::ModuleEntry) &&
            entry.each_decl.any?(RBS::AST::Ruby::Declarations::ModuleDecl)
        end

        def extends_concern?(entry, resolver)
          entry.context_decls.any? do |context, decl|
            decl.members.any? { |member| concern_extend?(member, [context, entry.name], resolver) }
          end
        end

        def concern_extend?(member, context, resolver)
          name = case member
                 when RBS::AST::Members::Extend then member.name
                 when RBS::AST::Ruby::Members::ExtendMember then member.module_name
                 end
          return false unless name&.name == :Concern

          CONCERN_TYPE_NAMES.include?(resolver.resolve(name, context:) || name)
        end

        def direct_concern_includes(entry, concerns, resolver)
          entry.context_decls.flat_map do |context, decl|
            decl.members.filter_map { |member| included_concern_name(member, [context, entry.name], concerns, resolver) }
          end.uniq
        end

        def included_concern_name(member, context, concerns, resolver)
          name = case member
                 when RBS::AST::Members::Include then member.name
                 when RBS::AST::Ruby::Members::IncludeMember then member.module_name
                 end
          return unless name

          resolved = resolver.resolve(name, context:) || name.absolute!
          resolved if concerns.include?(resolved)
        end

        def class_methods_module(environment, concern_name)
          target = RBS::TypeName[concern_name.to_namespace, :ClassMethods]
          entry = environment.class_decls[target]

          target if entry.is_a?(RBS::Environment::ModuleEntry) && entry.type_params.empty?
        end
      end

      private

      def included_concerns(members)
        members.filter_map do |member|
          next unless member.is_a?(RBS::AST::Members::Include)

          member.name if @extensions.key?(member.name)
        end
      end

      def extended_names(members)
        members.grep(RBS::AST::Members::Extend).to_set(&:name)
      end
    end

    def self.index(environment, resolver)
      Index.build(environment, resolver)
    end

    def self.install!
      target = RBS::InlineParser::Parser
      target.prepend(self) unless target.ancestors.include?(self)
    end

    def visit_call_node(node)
      return super unless Config.steep_settings.concern_class_methods && concern_class_methods_block?(node)
      return if skip_node?(node)

      synthetic = SyntheticModuleNode.new(node)
      decl = RBS::AST::Ruby::Declarations::ModuleDecl.new(buffer, CLASS_METHODS_NAME, synthetic)

      current_module.members << decl
      visit_class_or_module_body(decl, synthetic)
    end

    private

    def concern_class_methods_block?(node)
      node.receiver.nil? &&
        node.name == :class_methods &&
        node.arguments.nil? &&
        node.block.is_a?(Prism::BlockNode) &&
        current_module.is_a?(RBS::AST::Ruby::Declarations::ModuleDecl) &&
        active_support_concern?(current_module)
    end

    def active_support_concern?(module_decl)
      module_decl.members.any? { |member| concern_extend_member?(member) } ||
        concern_extend_statement?(module_decl.node)
    end

    def concern_extend_member?(member)
      member.is_a?(RBS::AST::Ruby::Members::ExtendMember) && CONCERN_NAMES.include?(member.module_name.to_s)
    end

    def concern_extend_statement?(node)
      return false unless node.is_a?(Prism::ModuleNode)

      ValueClasses.statements(node).any? do |statement|
        next false unless statement.is_a?(Prism::CallNode) && statement.receiver.nil? && statement.name == :extend

        arg = statement.arguments&.arguments&.first
        arg && LiteralInference.constant_path_names(arg) == %w[ActiveSupport Concern]
      end
    end
  end
end

SteepKit::ConcernClassMethods.install!
