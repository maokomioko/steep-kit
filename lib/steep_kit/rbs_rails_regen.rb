require 'pathname'
require 'shellwords'
require_relative 'config'
require_relative 'error'

module SteepKit
  # `steep-kit rbs-rails [Model ...]`: regenerates sig/rbs_rails deterministically
  # from the committed schema via `bin/rails rbs_rails:regen`, or a configured
  # `rbs_rails.command` for non-Rails ActiveRecord apps (e.g. Hanami).
  class RbsRailsRegen
    TASK = 'rbs_rails:regen'.freeze
    ONLY_ENV = 'RBS_RAILS_ONLY'.freeze

    class Shell
      def run(env, *command, chdir:)
        system(env, *command, chdir:) or raise Error, "#{command.join(' ')} failed"
      end
    end

    def self.only_models(env)
      names = env[ONLY_ENV].to_s.split(',').map(&:strip).reject(&:empty?)
      names.empty? ? nil : names
    end

    def self.only_env(names)
      { ONLY_ENV => (names.empty? ? nil : names.join(',')) }
    end

    def initialize(root:, models: [], shell: Shell.new, command: nil)
      @root = Pathname(root)
      @models = models.map(&:strip)
      @shell = shell
      @command = command
    end

    def call
      raise Error, 'model names must not be blank' if @models.any?(&:empty?)

      argv = resolved_command
      @shell.run(self.class.only_env(@models), *argv, chdir: @root.to_s)
    end

    private

    def resolved_command
      custom = @command || configured_command
      return Shellwords.shellsplit(custom) if custom

      raise Error, "bin/rails not found under #{@root}; run from the Rails application root" unless @root.join('bin/rails').executable?

      ['bin/rails', TASK]
    end

    def configured_command
      return unless Config.locate(root: @root)

      Config.load(root: @root).rbs_rails.command
    end
  end
end
