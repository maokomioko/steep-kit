RSpec.describe SteepKit::ImplicitNamespaces do
  def build_env(ruby_sources, rbs_sources: [], incremental: false)
    env = RBS::Environment.from_loader(RBS::EnvironmentLoader.new)
    rbs_sources.each_with_index { |content, index| env.add_source(parse_rbs("sig_#{index}.rbs", content)) }
    env = env.resolve_type_names if incremental
    added = ruby_sources.each_with_index.map { |content, index| parse_ruby("app_#{index}.rb", content) }
    added.each { |source| env.add_source(source) }

    only = incremental ? Set.new(added.flat_map(&:declarations)).compare_by_identity : nil
    env.resolve_type_names(only:)
  end

  def parse_rbs(name, content)
    buffer = RBS::Buffer.new(name:, content:)
    _, directives, decls = RBS::Parser.parse_signature(buffer)

    RBS::Source::RBS.new(buffer, directives, decls)
  end

  def parse_ruby(name, content)
    inline = RBS::InlineParser.parse(RBS::Buffer.new(name:, content:), Prism.parse(content))
    RBS::Source::Ruby.new(inline.buffer, inline.prism_result, inline.declarations, inline.diagnostics)
  end

  it 'synthesizes missing parent modules for compact-path Ruby classes and modules' do
    env = build_env(["class Avo::Actions::Access::Grants::Issue\n  # @rbs () -> ::String\n  def call = 'ok'\nend\n"])
    builder = RBS::DefinitionBuilder.new(env:)

    expect(env.module_decl?(RBS::TypeName.parse('::Avo::Actions::Access::Grants'))).to be(true)
    expect(builder.build_instance(RBS::TypeName.parse('::Avo::Actions::Access::Grants::Issue')).methods).to include(:call)
  end

  it 'preserves existing class declarations, avoids shadowing top-level constants, and updates on unload' do
    env = build_env(
      ["class Client::Transaction::Entry\nend\n", "module Core\n  class Reservation::Helper\n  end\nend\n"],
      rbs_sources: ["class Client\nend\nclass Reservation\nend\n"],
      incremental: true
    )

    expect(env.class_decl?(RBS::TypeName.parse('::Client'))).to be(true)
    expect(env.module_decl?(RBS::TypeName.parse('::Client::Transaction'))).to be(true)
    expect(env.constant_entry(RBS::TypeName.parse('::Core::Reservation'))).to be_nil

    reloaded = env.unload(['app_0.rb']).resolve_type_names
    expect(reloaded.constant_entry(RBS::TypeName.parse('::Client::Transaction'))).to be_nil
  end

  it 'does not synthesize missing parents for classic RBS files or when disabled' do
    env = build_env([], rbs_sources: ["class Missing::FromRbs\nend\n"])
    expect(env.constant_entry(RBS::TypeName.parse('::Missing'))).to be_nil

    with_fixture({}, "signature_paths: [app]\nsteep:\n  implicit_namespaces: false\n") do |root|
      SteepKit::Config.load(root:)
      disabled = build_env(["class A::B::C\nend\n"])
      expect(disabled.constant_entry(RBS::TypeName.parse('::A::B'))).to be_nil
    end
  end
end
