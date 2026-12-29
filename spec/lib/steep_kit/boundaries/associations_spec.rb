RSpec.describe SteepKit::Boundaries::Associations do
  def inflections_config(path)
    boundaries_config_with("  inflections: #{path}\n")
  end

  describe 'without inflections' do
    it 'requires ActiveSupport on the first association, not when prepared' do
      associations = described_class.new(root: Pathname(Dir.pwd), inflections: nil)
      allow(associations).to receive(:require).and_call_original

      associations.prepare

      expect(associations).not_to have_received(:require)
      expect(associations.class_name(:has_many, 'widgets')).to eq('Widget')
      expect(associations).to have_received(:require).with('active_support/inflector')
    end
  end

  describe 'with inflections' do
    it 'loads the file before scanning, although no file has an association' do
      files = base_files.merge('etc/inflections.rb' => "raise 'boom'\n")

      expect(boundary_errors(files, config: inflections_config('etc/inflections.rb')))
        .to eq(['boundaries.inflections etc/inflections.rb failed to load: RuntimeError: boom'])
    end

    it 'loads the file once however many associations there are' do
      source = "class Mine\n  belongs_to :widget\n  has_many :secrets\nend\n"
      files = base_files.merge('etc/inflections.rb' => "raise 'boom'\n", 'packs/a/models/mine.rb' => source)

      expect(boundary_errors(files, config: inflections_config('etc/inflections.rb')).size).to eq(1)
    end

    it 'reports a missing file without associations' do
      expect(boundary_errors(base_files, config: inflections_config('etc/missing.rb'))).to eq(['boundaries.inflections does not exist: etc/missing.rb'])
    end

    it 'reports a file that resolves outside the repository without loading it' do
      Dir.mktmpdir do |outside|
        Pathname(outside).join('evil.rb').write("raise 'must not execute'\n")
        analysis = analyze_after(base_files, config: inflections_config('etc/inflections.rb')) do |root|
          root.join('etc').mkpath
          root.join('etc/inflections.rb').make_symlink(Pathname(outside).join('evil.rb'))
        end

        expect(analysis.errors).to eq(['boundaries.inflections resolves outside the repository root: etc/inflections.rb'])
      end
    end

    it 'reports only the first line of a syntax error, without the absolute path of the file' do
      files = base_files.merge('etc/inflections.rb' => "def (\n")
      analysis = analyze_after(files, config: inflections_config('etc/inflections.rb')) { |_root| nil }

      expect(analysis.errors).to match([%r{\Aboundaries\.inflections etc/inflections\.rb failed to load: SyntaxError: etc/inflections\.rb:1: [^\n]*\z}])
    end

    it 'reports ActiveSupport as unavailable once, without associations' do
      allow(described_class).to receive(:new).and_wrap_original do |original, **options|
        original.call(**options).tap { |associations| allow(associations).to receive(:require).and_raise(LoadError) }
      end
      files = base_files.merge('etc/inflections.rb' => "X = 1\n")

      expect(boundary_errors(files, config: inflections_config('etc/inflections.rb')))
        .to eq(['ActiveSupport is not available, so association class names cannot be inferred (add activesupport to the bundle)'])
    end
  end
end
