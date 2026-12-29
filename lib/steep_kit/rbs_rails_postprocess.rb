require 'rbs'
require_relative 'config'
require_relative 'error'
require_relative 'rbs_rails_scopes'

module SteepKit
  # Post-processes one ActiveRecord model's rbs_rails signature before writing:
  #   - rewrites custom `attribute` types whose type object responds to `#rbs_type`
  #   - wraps PostgreSQL array columns in `::Array[...]`
  #   - emits missing concern-defined scopes recorded by RbsRailsScopes
  #   - inherits parent GeneratedRelationMethods for STI subclasses
  #   - deduplicates repeated method definitions inside the same class/module frame
  #   - annotates nilable attribute/association readers with `%a{pure}`
  #
  # Framework-agnostic ActiveRecord helper; works in Rails, Hanami, or standalone AR.
  class RbsRailsPostprocess
    PURE = '%a{pure}'.freeze
    NILABLE_READER = /\A(\s*)def (\w+): \(\) -> .+\?$/
    DEF_LINE = /\A\s*def (self\.)?(\w+[!?=]?):/
    OVERLOAD_LINE = /\A\s*\|/
    FRAME_OPEN = /\A\s*(?:class|module) /
    FRAME_CLOSE = /\A\s*end\s*\z/
    SETTING_KEYS = %i[
      postgres_arrays custom_type_rbs_type pure_nilable_readers
      concern_scopes sti_relation_methods dedupe_methods
    ].freeze

    class Result
      attr_reader :rbs, :rewritten, :annotated

      def initialize(rbs:, rewritten:, annotated:)
        @rbs = rbs
        @rewritten = rewritten
        @annotated = annotated
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [rbs, rewritten, annotated] == [other.rbs, other.rewritten, other.annotated]
      end
      alias eql? ==

      def hash
        [self.class, rbs, rewritten, annotated].hash
      end
    end

    def initialize(model, settings: Config.rbs_rails_settings, scopes: nil, **overrides)
      @model = model
      @settings = settings.with(**overrides.slice(*SETTING_KEYS))
      @scopes = scopes
    end

    def call(rbs)
      lines = rbs.lines
      rewritten = rewrite_overrides(lines)

      lines = inject_concern_scopes(lines) if @settings.concern_scopes
      lines = inject_sti_relation_methods(lines) if @settings.sti_relation_methods
      lines = dedupe_method_lines(lines) if @settings.dedupe_methods
      output = @settings.pure_nilable_readers ? annotate_pure(lines) : lines

      Result.new(rbs: output.join, rewritten:, annotated: output.size - lines.size)
    end

    private

    # An explicit #rbs_type wins over array wrapping.
    def overrides
      (@settings.postgres_arrays ? array_overrides : {}).merge(@settings.custom_type_rbs_type ? attribute_overrides : {})
    end

    def attribute_overrides
      @model.attribute_types.filter_map { |name, type| [name, type.rbs_type] if type.respond_to?(:rbs_type) }.to_h
    end

    def array_overrides
      @model.columns_hash.filter_map { |name, column| [name, :array] if column.respond_to?(:array) && column.array }.to_h
    end

    def rewrite_overrides(lines)
      count = 0
      overrides.each do |name, override|
        accessor = /\A(?<indent>\s*)def (?<name>#{Regexp.escape(name)}=?): (?<type>.+)$/
        lines.map! do |line|
          match = accessor.match(line) or next line

          rewritten = "#{match[:indent]}def #{match[:name]}: #{override_method_type(match[:type], override)}\n"
          count += 1 if rewritten != line
          rewritten
        end
      end
      count
    end

    def override_method_type(source, override)
      method_type = RBS::Parser.parse_method_type(source)
      column_type = method_type.type.return_type

      replacement = override_type(column_type, override) or return source

      method_type.update(type: method_type.type.map_type { |type| type == column_type ? replacement : type }).to_s
    rescue RBS::ParsingError => e
      raise Error, "#{@model.name} accessor `#{source}` is not a method type: #{e.message.lines.first&.strip}"
    end

    def override_type(column_type, override)
      optional = column_type.is_a?(RBS::Types::Optional)
      base = optional ? column_type.type : column_type
      replacement =
        if override == :array
          return if base.is_a?(RBS::Types::Bases::Any) || (base.is_a?(RBS::Types::ClassInstance) && base.name.to_s == '::Array')

          RBS::Types::ClassInstance.new(
            name: RBS::TypeName.parse('::Array'),
            args: [base],
            location: nil
          )
        else
          RBS::Parser.parse_type(override)
        end

      optional ? RBS::Types::Optional.new(type: replacement, location: nil) : replacement
    end

    def inject_concern_scopes(lines)
      scopes = (@scopes || RbsRailsScopes.scopes_for(@model)).uniq(&:name)
      return lines if scopes.empty?

      index, indent = relation_module_location(lines)
      return lines unless index

      insert_missing_scopes(lines, index, indent, scopes)
    end

    def insert_missing_scopes(lines, index, indent, scopes)
      relation_lines = block_lines(lines, index)
      class_lines = missing_scope_defs(scopes, lines, indent, singleton: true)
      rel_lines = missing_scope_defs(scopes, relation_lines, "#{indent}  ", singleton: false)
      return lines if class_lines.empty? && rel_lines.empty?

      output = lines.dup
      output.insert(index + 1, *rel_lines) unless rel_lines.empty?
      output.insert(index, *class_lines) unless class_lines.empty?
      output
    end

    def missing_scope_defs(scopes, existing_lines, indent, singleton:)
      prefix = singleton ? 'def self.' : 'def '
      relation = "::#{@model.name}::ActiveRecord_Relation"

      scopes.filter_map do |scope|
        pattern = /\A\s*#{Regexp.escape(prefix)}#{Regexp.escape(scope.name.to_s)}:/
        next if existing_lines.any? { |line| pattern.match?(line) }

        "#{indent}#{prefix}#{scope.name}: #{format_scope_signature(scope.parameters, relation)}\n"
      end
    end

    def block_lines(lines, start_index)
      depth = 0
      lines[start_index..].take_while do |line|
        depth += 1 if FRAME_OPEN.match?(line)
        depth -= 1 if FRAME_CLOSE.match?(line)
        depth.positive?
      end
    end

    def relation_module_location(lines)
      marker = /\A(?<indent>\s*)module ::#{Regexp.escape(@model.name)}::GeneratedRelationMethods\s*\z/
      index = lines.index { |line| marker.match?(line) }

      [index, marker.match(lines[index])[:indent]] if index
    end

    def format_scope_signature(parameters, relation)
      args = []
      block = nil

      parameters.each do |kind, name|
        param_name = name ? " #{name}" : ''
        case kind
        when :req then args << "untyped#{param_name}"
        when :opt then args << "?untyped#{param_name}"
        when :rest then args << "*untyped#{param_name}"
        when :keyreq then args << "#{name}: untyped"
        when :key then args << "?#{name}: untyped"
        when :keyrest then args << "**untyped#{param_name}"
        when :block then block = ' ?{ (*untyped) -> untyped }'
        end
      end
      "(#{args.join(', ')})#{block} -> #{relation}"
    end

    def inject_sti_relation_methods(lines)
      parent = sti_parent_name or return lines

      index, indent = relation_module_location(lines)
      return lines unless index

      include_stmt = "include ::#{parent}::GeneratedRelationMethods"
      return lines if block_lines(lines, index).any? { |line| line.strip == include_stmt }

      lines.dup.insert(index + 1, "#{indent}  #{include_stmt}\n")
    end

    def sti_parent_name
      return unless @model.respond_to?(:superclass)

      parent = @model.superclass
      return unless parent.respond_to?(:name) && parent.name && parent.name != 'ActiveRecord::Base'
      return if parent.respond_to?(:abstract_class?) && parent.abstract_class?
      return if defined?(::ActiveRecord::Base) && !(parent < ::ActiveRecord::Base)

      parent.name
    end

    def dedupe_method_lines(lines)
      frames = [Set.new]
      skipping = false

      lines.each_with_object([]) do |line, output|
        next if skipping && OVERLOAD_LINE.match?(line)

        skipping = false
        update_frames(frames, line)
        if duplicate_def?(frames, line)
          output.pop if output.last&.strip == PURE
          skipping = true
          next
        end
        output << line
      end
    end

    def duplicate_def?(frames, line)
      match = DEF_LINE.match(line)
      match && !frames.last.add?([match[1] ? :singleton : :instance, match[2]])
    end

    def update_frames(frames, line)
      frames.push(Set.new) if FRAME_OPEN.match?(line)
      frames.pop if FRAME_CLOSE.match?(line) && frames.size > 1
    end

    def annotate_pure(lines)
      writers = lines.filter_map { |line| line[/\bdef (\w+)=: /, 1] }.to_set
      lines.each_with_object([]) do |line, output|
        match = NILABLE_READER.match(line)
        output << "#{match[1]}#{PURE}\n" if match && writers.include?(match[2]) && output.last&.strip != PURE
        output << line
      end
    end
  end
end
