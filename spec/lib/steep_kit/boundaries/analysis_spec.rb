RSpec.describe SteepKit::Boundaries::Analysis do
  describe '#ok?' do
    it 'is true for a clean analysis' do
      expect(analyze_boundaries(base_files).ok?).to be(true)
    end

    it 'is false when there are violations' do
      files = base_files.merge('packs/a/models/mine.rb' => "class Mine\n  Secret\nend\n")
      analysis = analyze_boundaries(files)

      expect(analysis.errors).to eq([])
      expect(analysis.ok?).to be(false)
    end

    it 'is false when there are errors, which leave no violations to judge' do
      files = base_files.merge('packs/a/models/mine.rb' => "class Mine\n  Secret\n  def\nend\n")
      analysis = analyze_boundaries(files)

      expect(analysis.violations).to eq([])
      expect(analysis.references).to eq([])
      expect(analysis.ok?).to be(false)
    end
  end
end
