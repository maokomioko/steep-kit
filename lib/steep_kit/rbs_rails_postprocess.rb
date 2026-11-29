require 'rbs'
require_relative 'config'
require_relative 'error'

module SteepKit
  # Post-processes one ActiveRecord model's rbs_rails signature before writing:
  #   - rewrites custom `attribute` types whose type object responds to `#rbs_type`
  #   - wraps PostgreSQL array columns in `::Array[...]`
  #   - annotates nilable attribute/association readers with `%a{pure}` so Steep
  #     narrows `if record.attr` (opt-outable via `rbs_rails.pure_nilable_readers`)
  #
  # Framework-agnostic ActiveRecord helper; works in Rails, Hanami, or standalone AR.
  class RbsRailsPostprocess
    PURE = '%a{pure}'.freeze
    NILABLE_READER = /\A(\s*)def (\w+): \(\) -> .+\?$/

    Result = Data.define(:rbs, :rewritten, :annotated)

    def initialize(model, postgres_arrays: nil, custom_type_rbs_type: nil, pure_nilable_readers: nil)
      defaults = Config.rbs_rails_settings
      @model = model
      @postgres_arrays = postgres_arrays.nil? ? defaults.postgres_arrays : postgres_arrays
      @custom_type_rbs_type = custom_type_rbs_type.nil? ? defaults.custom_type_rbs_type : custom_type_rbs_type
      @pure_nilable_readers = pure_nilable_readers.nil? ? defaults.pure_nilable_readers : pure_nilable_readers
    end

    def call(rbs)
      lines = rbs.lines
      rewritten = rewrite_overrides(lines)
      output = @pure_nilable_readers ? annotate_pure(lines) : lines

      Result.new(rbs: output.join, rewritten:, annotated: output.size - lines.size)
    end

    private

    # An explicit #rbs_type wins over array wrapping.
    def overrides
      (@postgres_arrays ? array_overrides : {}).merge(@custom_type_rbs_type ? attribute_overrides : {})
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

          RBS::Types::ClassInstance.new(name: RBS::TypeName.parse('::Array'), args: [base], location: nil)
        else
          RBS::Parser.parse_type(override)
        end
      optional ? RBS::Types::Optional.new(type: replacement, location: nil) : replacement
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
