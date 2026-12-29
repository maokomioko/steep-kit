require 'rake'
require_relative 'config'
require_relative 'rbs_rails_regen'
require_relative 'rbs_rails_scopes'
require_relative 'rbs_rails_scratch'

# Rake glue for a consuming Rails app: `require 'steep_kit/rbs_rails_tasks'`
# inside a LoadError rescue where production bundles exclude the typecheck group.
namespace :rbs_rails do
  # rbs_rails records `enum` calls and SteepKit records `scope` calls before models load.
  task :install_hooks do
    require 'rbs_rails/active_record/enum'
    SteepKit::RbsRailsScopes.install!
  end

  desc 'Regenerate sig/rbs_rails from the schema through a scratch database'
  task regen: %i[install_hooks environment] do
    config = SteepKit::Config.locate(root: Rails.root) ? SteepKit::Config.load(root: Rails.root) : nil
    settings = config ? config.rbs_rails : SteepKit::Settings::RbsRails.default
    SteepKit::RbsRailsScratch.new(
      root: Rails.root,
      only: SteepKit::RbsRailsRegen.only_models(ENV),
      settings:
    ).call
  end
end
