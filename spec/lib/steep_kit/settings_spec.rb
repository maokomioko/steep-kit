require 'steep_kit/rbs_rails_postprocess'
require 'steep_kit/rbs_rails_scopes'

RSpec.describe SteepKit::Settings do
  describe 'Section value semantics' do
    it 'supports value equality, hash identity, #to_h, and #with' do
      first = SteepKit::Settings::Steep.default
      second = SteepKit::Settings::Steep.default.with(fast_group: 'app')

      expect(first).to eq(SteepKit::Settings::Steep.default)
      expect(first).to eql(SteepKit::Settings::Steep.default)
      expect(first.hash).to eq(SteepKit::Settings::Steep.default.hash)
      expect(first.to_h[:fast_group]).to be_nil
      expect(second.fast_group).to eq('app')
      expect(second).not_to eq(first)
    end

    it 'rejects unknown and missing keywords on .new and #with' do
      expect { SteepKit::Settings::Steep.default.with(typo: true) }
        .to raise_error(ArgumentError, /unknown keyword: :typo/)
      expect { SteepKit::Settings::Checks.new(rbs_collection: true) }
        .to raise_error(ArgumentError, /missing keyword:/)
    end

    it 'gives Settings::Boundaries section equality, #with, and #to_h' do
      parsed = SteepKit::Settings::Boundaries.parse(packages: ['packs/*'], sources: ['app/**/*.rb'])
      updated = parsed.with(public_path: 'api')

      expect(parsed).to eq(SteepKit::Settings::Boundaries.parse(packages: ['packs/*'], sources: ['app/**/*.rb']))
      expect(parsed.hash).to eq(SteepKit::Settings::Boundaries.parse(packages: ['packs/*'], sources: ['app/**/*.rb']).hash)
      expect(parsed.to_h[:public_path]).to eq('public')
      expect(updated.public_path).to eq('api')
      expect(updated).not_to eq(parsed)
    end
  end

  describe 'value object equality' do
    it 'preserves value equality across converted value classes' do
      change_set = SteepKit::OutputPlan::ChangeSet.new(changed_paths: ['a'], missing_paths: [], stale_paths: [])
      result = SteepKit::RbsRailsPostprocess::Result.new(rbs: 'class A; end', rewritten: 1, annotated: 0)
      scope = SteepKit::RbsRailsScopes::ScopeDef.new(name: :active, parameters: [])
      contribution = SteepKit::Passes::Contribution.new(segments: [], members: [])

      expect(change_set).to eq(SteepKit::OutputPlan::ChangeSet.new(changed_paths: ['a'], missing_paths: [], stale_paths: []))
      expect(result).to eq(SteepKit::RbsRailsPostprocess::Result.new(rbs: 'class A; end', rewritten: 1, annotated: 0))
      expect(scope).to eq(SteepKit::RbsRailsScopes::ScopeDef.new(name: :active, parameters: []))
      expect(contribution).to eq(SteepKit::Passes::Contribution.new(segments: [], members: []))
    end

    it 'preserves value equality across boundary record classes' do
      attrs = { path: 'a.rb', line: 1, constant: 'B', kind: :constant, from: 'packs/a', to: 'packs/b', owner_path: 'b.rb', public_api: false }
      ref = SteepKit::Boundaries::ResolvedReference.new(attrs)
      violation = SteepKit::Boundaries::Violation.new(reference: ref, reason: :private)
      definition = SteepKit::Boundaries::Definition.new(fqn: 'A', line: 1, written: 1, kind: :class)

      same_violation = SteepKit::Boundaries::Violation.new(reference: ref, reason: :private)
      other_violation = SteepKit::Boundaries::Violation.new(reference: ref, reason: :host)

      expect([ref == SteepKit::Boundaries::ResolvedReference.new(attrs), ref == 'other']).to eq([true, false])
      expect([violation == same_violation, violation == other_violation, violation == 'other']).to eq([true, false, false])
      expect([definition == SteepKit::Boundaries::Definition.new(fqn: 'A', line: 1, written: 1, kind: :class), definition == 'other']).to eq([true, false])
      expect(definition).not_to eq(SteepKit::Boundaries::Definition.new(fqn: 'A', line: 1, written: 1, kind: :class, shell: true))
    end

    it 'preserves value equality for NameReference, FileScan, and Analysis' do
      name_ref = SteepKit::Boundaries::NameReference.new(kind: :constant, names: ['A'], absolute: false, scopes: [], line: 1)
      scan = SteepKit::Boundaries::FileScan.new(path: 'a.rb', definitions: [], references: [name_ref], requires: [])
      analysis = SteepKit::Boundaries::Analysis.new({ errors: [], violations: [], references: [], packages: nil, files: ['a.rb'], left_out: [] })

      expect(name_ref).to eq(SteepKit::Boundaries::NameReference.new(kind: :constant, names: ['A'], absolute: false, scopes: [], line: 1))
      expect(name_ref).not_to eq('other')
      expect(scan).to eq(SteepKit::Boundaries::FileScan.new(path: 'a.rb', definitions: [], references: [name_ref], requires: []))
      expect(scan).not_to eq('other')
      expect(analysis).to eq(SteepKit::Boundaries::Analysis.new({ errors: [], violations: [], references: [], packages: nil, files: ['a.rb'], left_out: [] }))
      expect(analysis).not_to eq('other')
    end
  end
end
