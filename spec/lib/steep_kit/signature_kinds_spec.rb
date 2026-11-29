RSpec.describe SteepKit::SignatureKinds do
  include_context 'with a steep-kit fixture'

  let(:signature) { "class Example\nend\n" }
  let(:files) { { 'sig/handwritten/example.rbs' => signature } }
  let(:reader) { described_class.new(root:) }
  let(:path) { root.join('sig/handwritten/example.rbs') }

  describe '#call' do
    context 'with handwritten and generated RBS' do
      let(:files) do
        {
          'sig/handwritten/gems.rbs' => "module Admin\n  module Fields\n    class SelectField\n    end\n  end\nend\n",
          'sig/handwritten/reopen.rbs' => "module Admin::Fields::SelectField::Concerns\nend\n",
          'sig/projected/app/projected.rbs' => "module Projected\nend\n"
        }
      end

      it 'reads namespace kinds outside the projected output tree' do
        expect(reader.call).to eq(
          'Admin' => :module,
          'Admin::Fields' => :module,
          'Admin::Fields::SelectField' => :class,
          'Admin::Fields::SelectField::Concerns' => :module
        )
      end
    end

    context 'with an unchanged signature' do
      before do
        allow(RBS::Parser).to receive(:parse_signature).and_call_original
        reader.call
      end

      it 'reuses cached namespace kinds without parsing again' do
        expect(reader.call).to eq('Example' => :class)
        expect(RBS::Parser).to have_received(:parse_signature).once
      end
    end

    context 'when a signature changes with the same size and timestamp' do
      let(:signature) { "class Before\nend\n" }
      let!(:timestamp) { path.mtime }

      before do
        reader.call
        path.write("class AfterX\nend\n")
        File.utime(timestamp, timestamp, path)
      end

      it 'reads the edited namespace kind' do
        expect(reader.call).to eq('AfterX' => :class)
      end
    end

    context 'when a class declaration is deleted beside a module reopening' do
      before do
        root.join('sig/handwritten/module.rbs').write("module Example\nend\n")
        reader.call
        path.delete
      end

      it 'retains the module reopening' do
        expect(reader.call).to eq('Example' => :module)
      end
    end

    context 'with a broken signature that is later fixed' do
      before { path.write("class Example\n") }

      it 'raises on every call until fixed, then reads the fixed declaration' do
        2.times { expect { reader.call }.to raise_error(SteepKit::Error, /invalid RBS:/) }
        path.write("module Fixed\nend\n")

        expect(reader.call).to eq('Fixed' => :module)
      end
    end
  end
end
