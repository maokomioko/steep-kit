require 'find'
require 'open3'
require 'pathname'
require 'rubydex'
require_relative 'error'

module SteepKit
  # One indexed and resolved rubydex graph of the Ruby workspace.
  module WorkspaceGraph
    EXCLUDED_ROOT_DIRECTORIES = %w[
      .bundle
      .claude
      .gem_rbs_collection
      .git
      .github
      .idea
      .ruby-lsp
      .vscode
      coverage
      log
      node_modules
      public
      storage
      tmp
      vendor
    ].freeze
    INDEXABLE_EXTENSIONS = %w[.rb .rake .ru].freeze
    GIT_LS_FILES = [
      'git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--',
      *INDEXABLE_EXTENSIONS.map { |extension| "*#{extension}" },
      *EXCLUDED_ROOT_DIRECTORIES.map { |name| ":(exclude)#{name}" }
    ].freeze
    # Unset: git hooks export the first three, and pathspec switches narrow `*.rb`.
    GIT_ENV = %w[
      GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
      GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS
    ].to_h { |name| [name, nil] }.freeze

    def self.build(root)
      root = Pathname(root).realpath
      graph = Rubydex::Graph.configure_for_workspace(root.to_s)

      graph.index_all(ruby_files(root))
      graph.resolve
      graph
    rescue StandardError => e
      raise Error, "rubydex could not index the workspace: #{e.class}: #{e.message}"
    end

    def self.ruby_files(root)
      (git_ruby_files(root) || walked_ruby_files(root)).sort
    end
    private_class_method :ruby_files

    def self.git_ruby_files(root)
      return unless root.join('.git').exist?

      listing, status = Open3.capture2(GIT_ENV, *GIT_LS_FILES, chdir: root.to_s, err: File::NULL)
      return unless status.success?

      listing.split("\0").uniq.map { |path| root.join(path).to_s }.select { |path| indexable_file?(path) }
    rescue SystemCallError
      nil
    end
    private_class_method :git_ruby_files

    def self.walked_ruby_files(root)
      files = []
      Find.find(root.to_s) do |path|
        if excluded_root_directory?(root, path)
          Find.prune
        elsif indexable_file?(path)
          files << path
        end
      end
      files
    end
    private_class_method :walked_ruby_files

    def self.excluded_root_directory?(root, path)
      File.directory?(path) && File.dirname(path) == root.to_s &&
        EXCLUDED_ROOT_DIRECTORIES.include?(File.basename(path))
    end
    private_class_method :excluded_root_directory?

    def self.indexable_file?(path)
      File.file?(path) && INDEXABLE_EXTENSIONS.include?(File.extname(path))
    end
    private_class_method :indexable_file?
  end
end
