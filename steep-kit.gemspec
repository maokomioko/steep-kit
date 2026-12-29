require_relative 'lib/steep_kit/version'

Gem::Specification.new do |spec|
  spec.name = 'steep-kit'
  spec.version = SteepKit::VERSION
  spec.authors = ['Mike Eirih']
  spec.summary = 'Inline RBS projection, lint, performance, runtime, and package boundary tooling for Steep'
  spec.description = 'Companion toolkit for Ruby applications and gems typed with inline RBS and checked by Steep: ' \
    'projects runtime metaprogramming, infers literal and mixin contracts, lints annotations and ' \
    'record-constant keys, optimizes Steep execution, enforces package boundaries without Packwerk, ' \
    'and supports optional rbs_rails and runtime verification.'
  spec.homepage = 'https://github.com/maokomioko/steep-kit'
  spec.license = 'MIT'
  spec.required_ruby_version = '>= 3.3'

  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = spec.homepage
  spec.metadata['changelog_uri'] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata['rubygems_mfa_required'] = 'true'

  spec.files = Dir['CHANGELOG.md', 'LICENSE.md', 'README.md', 'lib/**/*.rb', 'exe/*']
  spec.bindir = 'exe'
  spec.executables = ['steep-kit']
  spec.require_paths = ['lib']

  spec.add_dependency 'prism'
  # Patch-level: the inline parser patches rely on RBS internals, WorkspaceGraph on rubydex 0.4.
  spec.add_dependency 'rbs', '~> 4.2.0'
  spec.add_dependency 'rubydex', '~> 0.4.0'
end
