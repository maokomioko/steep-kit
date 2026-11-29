require 'pathname'
require_relative 'error'

module SteepKit
  # `steep-kit rbs-rails [Model ...]`: regenerates sig/rbs_rails deterministically
  # from the committed schema via `bin/rails rbs_rails:regen`.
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

    def initialize(root:, models: [], shell: Shell.new)
      @root = Pathname(root)
      @models = models.map(&:strip)
      @shell = shell
    end

    def call
      raise Error, "bin/rails not found under #{@root}; run from the Rails application root" unless @root.join('bin/rails').executable?
      raise Error, 'model names must not be blank' if @models.any?(&:empty?)

      @shell.run(self.class.only_env(@models), 'bin/rails', TASK, chdir: @root.to_s)
    end
  end
end
