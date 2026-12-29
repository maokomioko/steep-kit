require 'rbs'
require_relative 'config'
require_relative 'error'
require_relative 'paths'

module SteepKit
  # Namespace kinds the host's own RBS declares: every sig/ tree except the
  # projected output tree. Project#kinds consults them for compact-path parents
  # the Ruby sources leave undeclared (such as a gem's class stubbed by the host).
  class SignatureKinds
    def initialize(root:, projected_root: Config::DEFAULT_PROJECTED_ROOT, exclude: [])
      @root = Pathname(root).expand_path
      @projected_root = projected_root
      @exclude = Array(exclude)
      @cache = {}
    end

    # Qualified name => :class | :module; a class declaration wins over module reopenings.
    def call
      current_paths = paths
      expanded = current_paths.to_set

      @cache.keep_if { |path, _| expanded.include?(path) }

      current_paths.each_with_object({}) do |path, kinds|
        kinds.merge!(kinds_for(path)) { |_, left, right| left == :class ? left : right }
      end
    end

    private

    def paths
      excluded = [@projected_root, *@exclude].map { |relative| @root.join(relative) }
      @root.glob('sig/**/*.rbs').sort.reject { |path| excluded.any? { |root| Paths.within?(path, root) } }
    end

    def kinds_for(path)
      content = path.binread.force_encoding(Encoding::UTF_8)
      cached = @cache[path]
      return cached[:kinds] if cached && cached[:content] == content

      kinds = {}
      declarations(path, content).each { |declaration| collect(declaration, RBS::Namespace.root, kinds) }
      @cache[path] = {
        content:,
        kinds:
      }

      kinds
    end

    def declarations(path, content)
      raise SourceError.new(path.relative_path_from(@root).to_s, 'not valid UTF-8') unless content.valid_encoding?

      RBS::Parser.parse_signature(RBS::Buffer.new(name: path.relative_path_from(@root).to_s, content:))[2]
    rescue RBS::ParsingError => e
      raise Error, "invalid RBS: #{e.message}"
    end

    def collect(declaration, namespace, kinds)
      class_decl = declaration.is_a?(RBS::AST::Declarations::Class)
      return unless class_decl || declaration.is_a?(RBS::AST::Declarations::Module)

      name = declaration.name.with_prefix(namespace)
      qualified = name.relative!.to_s

      kinds[qualified] = class_decl ? :class : kinds.fetch(qualified, :module)
      declaration.members.each { |member| collect(member, name.to_namespace, kinds) }
    end
  end
end
