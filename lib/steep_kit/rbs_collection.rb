require 'pathname'
require 'rbs'
require_relative 'error'

module SteepKit
  # Ensures the installed RBS collection matches rbs_collection.lock.yaml.
  # Repositories without rbs_collection.yaml skip the stage.
  class RbsCollection
    # Git hooks export repository-local GIT_* variables that hijack nested git
    # operations inside `rbs collection install`.
    GIT_ENV_KEYS = %w[
      GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY
      GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_PREFIX
      GIT_SUPER_PREFIX GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
    ].freeze

    def initialize(root:, stdout: $stdout)
      @root = Pathname(root)
      @stdout = stdout
    end

    def run
      return unless config_path.file?
      raise Error, "rbs collection lockfile is missing: #{lockfile_path}" unless lockfile_path.file?

      with_clean_git_env do
        installer = installer_for(lockfile_path)
        return @stdout.puts('rbs-collection: up to date') if available?(installer)

        install(installer)
        available!(installer)
        @stdout.puts("rbs-collection: installed from #{lockfile_path.basename}")
      end
    end

    private

    def with_clean_git_env
      saved = GIT_ENV_KEYS.each_with_object({}) { |key, acc| acc[key] = ENV.delete(key) if ENV.key?(key) }
      yield
    ensure
      saved&.each { |key, value| ENV[key] = value }
    end

    def config_path
      @root.join(RBS::Collection::Config::PATH)
    end

    def lockfile_path
      RBS::Collection::Config.to_lockfile_path(config_path)
    end

    def installer_for(path)
      RBS::Collection::Installer.new(lockfile_path: path, stdout: @stdout)
    rescue StandardError => e
      raise Error, "rbs collection lockfile #{path.basename} is unusable: #{e.class}: #{e.message}"
    end

    def available?(installer)
      installer.lockfile.check_rbs_availability!
      true
    rescue StandardError
      false
    end

    def install(installer)
      installer.install_from_lockfile
    rescue StandardError => e
      raise Error, "rbs collection install failed: #{e.class}: #{e.message}"
    end

    def available!(installer)
      installer.lockfile.check_rbs_availability!
    rescue StandardError => e
      raise Error, "rbs collection is incomplete after install (a locked gem is unavailable from its source): #{e.class}: #{e.message}"
    end
  end
end
