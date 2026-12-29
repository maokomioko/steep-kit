# Fixture helpers for package boundary specs: packs under packs/, a host under app/.
module BoundariesHelper
  BOUNDARIES_CONFIG = <<~YAML.freeze
    signature_paths: [app]
    boundaries:
      packages: [packs/*]
      sources:
        - '{app,config,lib,packs}/**/*.{rb,rake,erb}'
  YAML

  # The advice every aggregated extension error ends with.
  def not_ruby_advice
    'narrow the pattern, extend boundaries.exclude, or list the extension in boundaries.ruby_extensions if it is Ruby'
  end

  def boundaries_config
    BOUNDARIES_CONFIG
  end

  def manifest(dependencies = [], **options)
    document = { 'dependencies' => dependencies }
    document['visible_to'] = options[:visible_to] if options.key?(:visible_to)
    document.to_yaml
  end

  # Packs a and b with a depending on b; b owns Widget (public) and Secret (private); the host owns HostBase.
  def base_files
    {
      'app/models/host_base.rb' => "class HostBase\nend\n",
      'packs/a/models/a_base.rb' => "class ABase\nend\n",
      'packs/a/package.yml' => manifest(['packs/b']),
      'packs/b/package.yml' => manifest,
      'packs/b/public/models/widget.rb' => "class Widget\nend\n",
      'packs/b/models/secret.rb' => "class Secret\nend\n"
    }
  end

  # base_files plus a public namespace Shop with Shop::Thing in packs/b.
  def shop_files
    base_files.merge(
      'packs/b/public/models/shop.rb' => "module Shop\nend\n",
      'packs/b/public/models/shop/thing.rb' => "module Shop\n  class Thing\n  end\nend\n"
    )
  end

  # The cross-package references of one file, with `source` written to `path` next to `files`.
  def refs(source, files: shop_files, path: 'packs/a/models/mine.rb', config: boundaries_config)
    cross_references(files.merge(path => source), config:).select { |line| line.start_with?(path) }
  end

  def boundary_violations(files, config: boundaries_config)
    analysis = analyze_boundaries(files, config:)
    raise "Unexpected boundary errors: #{analysis.errors.join('; ')}" if analysis.errors.any?

    analysis.violations.map(&:message)
  end

  def boundary_errors(files, config: boundaries_config)
    analyze_boundaries(files, config:).errors
  end

  def boundaries_config_with(extra)
    "#{boundaries_config}#{extra}"
  end

  # Analyzes a fixture after the block changed it on disk (symlinks, modes).
  def analyze_after(files, config: boundaries_config)
    with_fixture(files, config) do |root|
      yield root
      SteepKit::Boundaries.analyze(SteepKit::Config.load(root:))
    end
  end

  # One package per key, depending on the packages named in its list, each with one file.
  def package_set(dependencies)
    manifests = dependencies.to_h { |name, list| ["packs/#{name}/package.yml", manifest(list.map { |dependency| "packs/#{dependency}" })] }
    classes = dependencies.keys.to_h { |name| ["packs/#{name}/models/#{name}_base.rb", "class #{name.upcase}Base\nend\n"] }

    manifests.merge(classes).merge('app/models/host_base.rb' => "class HostBase\nend\n")
  end

  # A package with one file, so it counts as scanned.
  def package_files(name, dependencies = [])
    {
      "packs/#{name}/package.yml" => manifest(dependencies),
      "packs/#{name}/models/#{name}_base.rb" => "class #{name.capitalize}Base\nend\n"
    }
  end

  def run_boundaries(files, config: boundaries_config)
    with_fixture(files, config) do |root|
      stdout = StringIO.new
      stderr = StringIO.new
      status = SteepKit::LintBoundaries.new(config: SteepKit::Config.load(root:), stdout:, stderr:).run
      [status, stdout.string, stderr.string]
    end
  end

  def analyze_boundaries(files, config: boundaries_config)
    with_fixture(files, config) { |root| SteepKit::Boundaries.analyze(SteepKit::Config.load(root:)) }
  end

  # "path:line Constant -> owner package (kind)" for every cross-package reference.
  def cross_references(files, config: boundaries_config)
    analysis = analyze_boundaries(files, config:)
    raise "Unexpected boundary errors: #{analysis.errors.join('; ')}" if analysis.errors.any?

    analysis.cross_package_references.map do |reference|
      "#{reference.path}:#{reference.line} #{reference.constant} -> #{reference.to} (#{reference.kind})"
    end
  end
end
