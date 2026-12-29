require 'prism'
require 'rbs'
require_relative '../literal_inference'
require_relative '../rbs_builder'
require_relative '../source_analysis'

module SteepKit
  module Passes
    # Opt-in pass for ActiveSupport::CurrentAttributes subclasses: projects
    # singleton and instance readers/writers for `attribute :name` declarations.
    class CurrentAttributes
      BASE_CLASSES = %w[ActiveSupport::CurrentAttributes].freeze
      ANNOTATION = /\A#:\s+(?<type>.+)/

      def call(analysis, project)
        return [] unless analysis.source.include?('attribute')

        current_classes = project.descendants_of(BASE_CLASSES)
        analysis.prism_namespaces.filter_map do |namespace|
          next unless namespace.node.is_a?(Prism::ClassNode) && current_classes.include?(SourceAnalysis.qualified_name(namespace.segments))

          members = attribute_members(
            analysis,
            namespace,
            project.inline_members_at(namespace.segments)
          )
          Contribution.new(segments: namespace.segments, members:) unless members.empty?
        end
      end

      private

      def attribute_members(analysis, namespace, declared)
        defined_instance = Passes.instance_def_names(declared).to_set
        defined_singleton = Passes.singleton_def_names(declared).to_set
        annotations = trailing_annotations(analysis)

        attribute_calls(analysis, namespace).flat_map do |call|
          members_for_call(call, annotations, defined_instance, defined_singleton)
        end
      end

      def attribute_calls(analysis, namespace)
        analysis.body_statements(namespace.node).select do |statement|
          statement.is_a?(Prism::CallNode) && statement.receiver.nil? &&
            statement.name == :attribute && !analysis.skipped?(statement)
        end
      end

      def members_for_call(call, annotations, defined_instance, defined_singleton)
        arguments = call.arguments&.arguments || []
        names = arguments.grep(Prism::SymbolNode).map(&:unescaped)
        type = attribute_type(call, arguments, annotations)

        names.flat_map { |name| accessors_for(name, type, defined_instance, defined_singleton) }
      end

      def accessors_for(name, type, defined_instance, defined_singleton)
        members = []
        writer = :"#{name}="

        members << method_def(name, :singleton, "() -> #{type}") unless defined_singleton.include?(name.to_sym)
        members << method_def(writer, :singleton, "(#{type} value) -> #{type}") unless defined_singleton.include?(writer)
        members << method_def(name, :instance, "() -> #{type}") unless defined_instance.include?(name.to_sym)
        members << method_def(writer, :instance, "(#{type} value) -> #{type}") unless defined_instance.include?(writer)
        members
      end

      def method_def(name, kind, signature)
        RbsBuilder.method_definition(
          name,
          kind:,
          overloads: RbsBuilder.overloads([RbsBuilder.method_type(signature)])
        )
      end

      def attribute_type(call, arguments, annotations)
        annotated = annotations[call.location.end_line]
        return annotated if annotated && valid_type?(annotated)

        default_type(arguments) || 'untyped'
      end

      def default_type(arguments)
        kw = arguments.find { |arg| arg.is_a?(Prism::KeywordHashNode) } or return

        assoc = kw.elements.find { |el| el.is_a?(Prism::AssocNode) && el.key.is_a?(Prism::SymbolNode) && el.key.unescaped == 'default' }
        return unless assoc

        LiteralInference.new.type_for(assoc.value)
      end

      def trailing_annotations(analysis)
        analysis.prism.comments.filter_map do |comment|
          text = comment.slice
          match = text.valid_encoding? && text.strip.match(ANNOTATION)
          [comment.location.start_line, match[:type]] if match
        end.to_h
      end

      def valid_type?(type)
        !RBS::Parser.parse_type(type, require_eof: true).nil?
      rescue RBS::ParsingError
        false
      end
    end
  end
end
