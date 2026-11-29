require 'tmpdir'

# Shared tmpdir workspace: a steep-kit config plus the given source files.
module FixtureHelper
  ACTION_SOURCE = <<~RUBY.freeze
    class Create
      include Actions::Base

      # @rbs (name: String) -> String
      def call(name:)
        name
      end
    end
  RUBY

  DEFAULT_CONFIG = <<~YAML.freeze
    signature_paths:
      - app
    checked_paths:
      - app
  YAML

  def with_fixture(files = {}, config = DEFAULT_CONFIG)
    Dir.mktmpdir { |dir| yield write_fixture(Pathname(dir), files, config) }
  end

  def write_fixture(root, files, config = DEFAULT_CONFIG)
    root.join('.steep-kit.yml').write(config) unless files.keys.any? { |path| SteepKit::Config::CONFIG_FILES.include?(path) }
    files.each do |path, content|
      absolute = root.join(path)
      absolute.dirname.mkpath
      absolute.write(content)
    end
    root
  end
end
