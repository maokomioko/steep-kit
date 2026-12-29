require 'steep_kit'

# Specs read generated files back with the process default; keep the suite
# independent of the shell locale.
Encoding.default_external = Encoding::UTF_8

Dir[File.join(__dir__, 'support', '**', '*.rb')].each { |file| require file }

RSpec.configure do |config|
  config.include FixtureHelper
  config.include BoundariesHelper
  config.order = :random
  config.after { SteepKit::Config.install(nil) }
end
