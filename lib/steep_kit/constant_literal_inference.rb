require 'prism'
require 'rbs'
require_relative 'config'
require_relative 'constant_table'

module SteepKit
  # Prepend-patch upgrading ConstantDecl#type with literal inference.
  # An explicit `#:` annotation always wins.
  module ConstantLiteralInference
    # Weak keys so long-lived langserver processes drop re-parsed buffers.
    TABLES = ObjectSpace::WeakKeyMap.new

    def self.table_for(buffer)
      TABLES[buffer] ||= ConstantTable.new(Prism.parse(buffer.content))
    end

    def self.install!
      target = RBS::AST::Ruby::Declarations::ConstantDecl
      target.prepend(self) unless target.ancestors.include?(self)
    end

    def type
      return super if type_annotation || !Config.steep_settings.literal_constants

      @literal_inference_type ||= begin # rubocop:disable Naming/MemoizedInstanceVariableName -- namespaced ivar on a patched third-party class
        inferred = ConstantLiteralInference.table_for(buffer).type_at(node)
        (inferred && RBS::Parser.parse_type(inferred, require_eof: true)) || super
      end
    end
  end
end

SteepKit::ConstantLiteralInference.install!
