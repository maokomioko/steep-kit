RSpec.describe SteepKit::RbsRailsRegen do
  let(:shell) do
    Class.new do
      attr_reader :ran

      def initialize
        @ran = []
      end

      def run(env, *command, chdir:)
        @ran << [env, command, chdir]
      end
    end
  end

  let(:root) { Pathname(Dir.mktmpdir) }

  before do
    root.join('bin').mkpath
    root.join('bin/rails').write("#!/bin/sh\n")
    root.join('bin/rails').chmod(0o755)
  end

  after { FileUtils.remove_entry(root) if root.exist? }

  def regen(models: [])
    recorder = shell.new
    described_class.new(root:, models:, shell: recorder).call
    recorder
  end

  describe '.only_models and .only_env' do
    it 'carry the model filter through the environment' do
      expect(described_class.only_models({})).to be_nil
      expect(described_class.only_models('RBS_RAILS_ONLY' => ' , ')).to be_nil
      expect(described_class.only_models('RBS_RAILS_ONLY' => 'Order, LineItem')).to eq(%w[Order LineItem])
      expect(described_class.only_env([])).to eq('RBS_RAILS_ONLY' => nil)
      expect(described_class.only_env(%w[Order LineItem])).to eq('RBS_RAILS_ONLY' => 'Order,LineItem')
    end
  end

  describe '#call' do
    it 'runs rbs_rails:regen via bin/rails and passes targeted models' do
      expect(regen.ran).to eq([[{ 'RBS_RAILS_ONLY' => nil }, %w[bin/rails rbs_rails:regen], root.to_s]])
      expect(regen(models: %w[Order LineItem]).ran.first.first).to eq('RBS_RAILS_ONLY' => 'Order,LineItem')
    end

    it 'rejects blank model names and a missing bin/rails' do
      expect { regen(models: [' ']) }.to raise_error(SteepKit::Error, /must not be blank/)

      root.join('bin/rails').delete
      expect { regen }.to raise_error(SteepKit::Error, %r{bin/rails not found})
    end

    it 'runs a configured rbs_rails.command without requiring bin/rails' do
      root.join('bin/rails').delete
      root.join('.steep-kit.yml').write("signature_paths: [app]\nrbs_rails:\n  command: 'bundle exec rake rbs_rails:models'\n")

      expect(regen(models: ['Order']).ran).to eq([[{ 'RBS_RAILS_ONLY' => 'Order' }, %w[bundle exec rake rbs_rails:models], root.to_s]])
    end
  end
end
