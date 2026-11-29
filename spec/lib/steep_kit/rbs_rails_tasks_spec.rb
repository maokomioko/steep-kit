require 'steep_kit/rbs_rails_tasks'

RSpec.describe 'steep_kit/rbs_rails_tasks' do # rubocop:disable RSpec/DescribeClass -- a require entry point, not a class
  it 'defines rbs_rails:regen after the enum hook and environment, without upstream tasks' do
    expect(Rake::Task['rbs_rails:regen'].prerequisites.map(&:to_s)).to eq(%w[install_hooks environment])
    expect(Rake::Task.task_defined?('rbs_rails:all')).to be(false)
    expect(Rake::Task.task_defined?('rbs_rails:generate_rbs_for_models')).to be(false)
  end

  it 'hands the scratch regen the decoded RBS_RAILS_ONLY filter and config settings' do
    with_fixture({}, "signature_paths: [app]\nrbs_rails:\n  pure_nilable_readers: false\n") do |root|
      scratch = instance_double(SteepKit::RbsRailsScratch, call: nil)
      allow(SteepKit::RbsRailsScratch).to receive(:new).and_return(scratch)
      stub_const('Rails', Module.new { define_singleton_method(:root) { root } })
      stub_const('ENV', { 'RBS_RAILS_ONLY' => 'Order, Customer' })

      Rake::Task['rbs_rails:regen'].execute

      expect(SteepKit::RbsRailsScratch).to have_received(:new).with(
        root:,
        only: %w[Order Customer],
        settings: SteepKit::Settings::RbsRails.parse(pure_nilable_readers: false)
      )
      expect(scratch).to have_received(:call)
    end
  end
end
