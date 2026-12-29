module SteepKit
  module Boundaries
    HOST = '.'.freeze

    # A constant a file defines: its fully qualified name, the line, written segment count, and definition kind.
    # `shell` marks a class or module header whose body holds only class or module headers.
    class Definition
      attr_reader :fqn, :line, :written, :kind

      def initialize(fqn:, line:, written:, kind:, shell: false)
        @fqn = fqn
        @line = line
        @written = written
        @kind = kind
        @shell = shell
        freeze
      end

      # Whether the header only nests a new constant under `candidate`, which adds nothing to its body.
      def nests_in?(candidate)
        header? && (candidate != fqn || @shell)
      end

      def header?
        %i[class subclass module].include?(kind)
      end

      def singleton?
        fqn.include?('#<')
      end

      def ownable?
        kind != :constant_update && !singleton?
      end

      def leaf_name
        fqn.split('::').last
      end

      def shell?
        @shell
      end

      def ==(other)
        other.is_a?(self.class) && [fqn, line, written, kind, shell?] == [other.fqn, other.line, other.written, other.kind, other.shell?]
      end
      alias eql? ==

      def hash
        [self.class, fqn, line, written, kind, shell?].hash
      end
    end

    # A constant name a file mentions, with the lexical scopes (innermost first) it appears in.
    class NameReference
      ATTRIBUTES = %i[kind names absolute scopes line exclude api_signature].freeze

      attr_reader(*ATTRIBUTES)

      def initialize(attributes)
        @kind = attributes.fetch(:kind)
        @names = attributes.fetch(:names)
        @absolute = attributes.fetch(:absolute)
        @scopes = attributes.fetch(:scopes)
        @line = attributes.fetch(:line)
        @exclude = attributes[:exclude]
        @api_signature = attributes.fetch(:api_signature, false)
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && identity == other.identity
      end
      alias eql? ==

      def hash
        [self.class, identity].hash
      end

      protected

      def identity
        [kind, names, absolute, scopes, line, exclude, api_signature]
      end
    end

    # A constant name written in a YAML file under a configured key, with the patterns of the files that may define it
    # (`allowed`, nil until an entry judges it).
    class YamlName
      ATTRIBUTES = %i[path line name key allowed].freeze

      attr_reader(*ATTRIBUTES)

      def initialize(path:, line:, name:, key:, allowed: nil)
        @path = path
        @line = line
        @name = name
        @key = key
        @allowed = allowed
        freeze
      end

      def allowed_in(patterns)
        self.class.new(path:, line:, name:, key:, allowed: patterns)
      end

      def ==(other)
        other.is_a?(self.class) && identity == other.identity
      end
      alias eql? ==

      def hash
        [self.class, identity].hash
      end

      protected

      def identity
        ATTRIBUTES.map { |attribute| public_send(attribute) }
      end
    end

    class FileScan
      attr_reader :path, :definitions, :references, :requires

      def initialize(path:, definitions:, references:, requires:)
        @path = path
        @definitions = definitions
        @references = references
        @requires = requires
        freeze
      end

      def ==(other)
        other.is_a?(self.class) && [path, definitions, references, requires] == [other.path, other.definitions, other.references, other.requires]
      end
      alias eql? ==

      def hash
        [self.class, path, definitions, references, requires].hash
      end
    end

    class ResolvedReference
      ATTRIBUTES = %i[path line constant kind from to owner_path public_api api_signature key allowed].freeze

      attr_reader(*ATTRIBUTES)

      def initialize(attributes)
        @path = attributes.fetch(:path)
        @line = attributes.fetch(:line)
        @constant = attributes.fetch(:constant)
        @kind = attributes.fetch(:kind)
        @from = attributes.fetch(:from)
        @to = attributes.fetch(:to)
        @owner_path = attributes.fetch(:owner_path)
        @public_api = attributes.fetch(:public_api)
        @api_signature = attributes.fetch(:api_signature, false)
        @key = attributes[:key]
        @allowed = attributes[:allowed]
        freeze
      end

      def cross_package?
        from != to
      end

      def public?
        public_api
      end

      def reopening?
        kind == :definition
      end

      # A YAML name no scanned file owns.
      def unowned?
        to.nil?
      end

      def sort_key
        [path, line, constant, kind.to_s]
      end

      def ==(other)
        other.is_a?(self.class) && identity == other.identity
      end
      alias eql? ==

      def hash
        identity.hash
      end

      protected

      def identity
        [path, line, constant, kind, from, to, owner_path, public_api, api_signature, key, allowed]
      end
    end

    class Violation
      attr_reader :reason

      def initialize(reference:, reason:)
        @reference = reference
        @reason = reason
        freeze
      end

      def path = @reference.path
      def line = @reference.line
      def constant = @reference.constant
      def kind = @reference.kind
      def from = @reference.from
      def to = @reference.to
      def owner_path = @reference.owner_path
      def key = @reference.key

      def message
        "#{path}:#{line}: #{constant} #{detail}"
      end

      def dedupe_key
        [path, line, constant, reason]
      end

      def ==(other)
        other.is_a?(self.class) && @reference == other.reference && reason == other.reason
      end
      alias eql? ==

      def hash
        [self.class, @reference, reason].hash
      end

      protected

      attr_reader :reference

      private

      def detail
        case reason
        when :host then 'belongs to the host, which packages cannot reference'
        when :not_visible then "belongs to #{to}, which is not visible to #{caller_label}"
        when :undeclared then "belongs to #{to}, which #{from} does not depend on"
        when :reopening then "belongs to #{to} and cannot be reopened from #{caller_label}"
        when :unknown_name then "is not owned by any scanned file (named under #{key})"
        when :wrong_owner then "is defined in #{owner_path}, outside what #{key} may name (#{@reference.allowed.join(', ')})"
        when :public_api_leak then "is private to #{to} (#{owner_path}) and cannot appear in its public API"
        else constant == owner_path ? "is private to #{to}" : "is private to #{to} (#{owner_path})"
        end
      end

      def caller_label
        from == HOST ? 'the host' : from
      end
    end
  end
end
