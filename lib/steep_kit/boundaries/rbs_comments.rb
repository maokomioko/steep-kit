require 'rbs'

module SteepKit
  module Boundaries
    # Extracts constant type references from inline RBS comments (`# @rbs`, `#:`, `#[...]`).
    module RbsComments
      extend self

      def extract(path, source, comments)
        return [] if comments.empty? || source.encoding == Encoding::BINARY || !source.valid_encoding?
        return [] unless source.include?('@rbs') || source.include?('#:') || source.include?('#[')

        buffer = RBS::Buffer.new(name: path, content: source)
        RBS::AST::Ruby::CommentBlock.build(buffer, comments).flat_map { |block| references_in(buffer, block) }
      end

      private

      def references_in(buffer, block)
        found = []

        if block.trailing?
          collect_trailing(buffer, block, found)
        else
          block.each_paragraph([]) { |annotation| collect_annotation(annotation, block, found) }
        end

        found
      end

      def collect_trailing(buffer, block, found)
        annotation = block.trailing_annotation([])

        if annotation.is_a?(RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError) && block.comments.size > 1
          first = RBS::AST::Ruby::CommentBlock.new(buffer, [block.comments.first])
          collect_annotation(first.trailing_annotation([]), first, found)

          rest = RBS::AST::Ruby::CommentBlock.new(buffer, block.comments.drop(1))
          rest.each_paragraph([]) { |item| collect_annotation(item, rest, found) }
        else
          collect_annotation(annotation, block, found)
        end
      end

      def collect_annotation(annotation, block, found)
        return unless annotation.respond_to?(:map_type_name)

        line = annotation.location.start_line
        offset = comment_offset(block, line)
        ivar = annotation.is_a?(RBS::AST::Ruby::Annotations::InstanceVariableAnnotation)

        annotation.map_type_name do |name|
          collect_name(
            name,
            line,
            offset,
            ivar,
            found
          )
          name
        end
        collect_type_params(annotation, line, offset, found)
      end

      def collect_type_params(annotation, line, offset, found)
        method_types = case annotation
                       when RBS::AST::Ruby::Annotations::MethodTypesAnnotation then annotation.overloads.map(&:method_type)
                       when RBS::AST::Ruby::Annotations::ColonMethodTypeAnnotation then [annotation.method_type]
                       else return
                       end

        method_types.each do |method_type|
          method_type.type_params.each do |param|
            param.upper_bound_type&.map_type_name do |name|
              collect_name(
                name,
                line,
                offset,
                false,
                found
              )
              name
            end
          end
        end
      end

      def collect_name(name, line, offset, ivar, found)
        segments = segments_for(name)
        return unless segments

        segments, absolute = normalize(segments, name.absolute?)
        found << { names: segments.freeze, absolute:, line:, offset:, ivar: }
      end

      def segments_for(name)
        if name.class?
          [*name.namespace.path, name.name].map(&:to_s)
        elsif !name.namespace.empty?
          name.namespace.path.map(&:to_s)
        end
      end

      def normalize(segments, absolute)
        skip = 0
        skip += 1 while segments[skip] == 'Object' && skip < segments.size - 1

        skip.zero? ? [segments, absolute] : [segments.drop(skip), true]
      end

      def comment_offset(block, line)
        comment = block.comments.find { |item| item.location.start_line == line } || block.comments.first
        comment.location.start_offset
      end
    end
  end
end
