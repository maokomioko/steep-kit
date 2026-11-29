require 'pathname'
require 'rbs'
require_relative 'error'

module SteepKit
  # Ensures the installed RBS collection matches rbs_collection.lock.yaml.
  # Repositories without rbs_collection.yaml skip the stage.
  class RbsCollection
    def initialize(root:, stdout: $stdout)
      @root = Pathname(root)
      @stdout = stdout
    end

    def run
      return unless config_path.file?
      raise Error, "rbs collection lockfile is missing: #{lockfile_path}" unless lockfile_path.file?

      installer = installer_for(lockfile_path)
      return @stdout.puts('rbs-collection: up to date') if available?(installer)

      install(installer)
      available!(installer)
      @stdout.puts("rbs-collection: installed from #{lockfile_path.basename}")
    end

    private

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
