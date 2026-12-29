RSpec.describe SteepKit::Boundaries::ErbSkeleton do
  def skeleton(source)
    described_class.call(source).lines.drop(1).join.delete_suffix("\nend\n")
  end

  it 'blanks everything outside tags and keeps code at its original column' do
    source = "<p><%= Widget.new %></p>\n"

    expect(skeleton(source)).to eq("       Widget.new ;     \n")
    expect(skeleton(source).index('Widget')).to eq(source.index('Widget'))
  end

  it 'turns the closing tag into a statement separator so block forms parse' do
    source = "<%= form_with do |f| %>\n  x\n<% end -%>\n"

    expect(skeleton(source)).to eq("    form_with do |f| ; \n   \n   end  ; \n")
    expect(Prism.parse(described_class.call(source))).to be_success
  end

  it 'blanks comment tags and literal tag markers but keeps their newlines' do
    expect(skeleton("<%# Widget\nmore %>\n<%% Widget %%>\n")).to eq("          \n       \n              \n")
  end

  it 'blanks a Ruby comment so the closing separator and later tags stay code' do
    expect(skeleton("<% x = 1 # note %> <%= Widget %>\n")).to eq("   x = 1        ;      Widget ; \n")
  end

  it 'keeps a # inside a string literal' do
    expect(skeleton("<%= '#a' %>\n")).to eq("    '#a' ; \n")
  end

  it 'raises with the line of a tag that never closes' do
    expect { described_class.call("a\nb <%= Widget\n") }.to raise_error(described_class::Unterminated) { |error| expect(error.line).to eq(2) }
    expect { described_class.call("\n<%= Widget\n") }.to raise_error(described_class::Unterminated) { |error| expect(error.line).to eq(2) }
  end

  it 'matches only paths ending with .erb' do
    expect(described_class.template?('app/views/x.html.erb')).to be(true)
    expect(described_class.template?('app/views/x.erb.rb')).to be(false)
  end

  it 'wraps the skeleton in one line so reported lines shift by one' do
    expect(described_class.call("<%= 1 %>\n")).to start_with("def __erb__\n")
    expect(described_class::LINE_OFFSET).to eq(1)
  end

  it 'parses top-level yield and return in templates' do
    expect(Prism.parse(described_class.call("<% return unless x %>\n<%= yield %>\n"))).to be_success
  end

  it 'handles multibyte Ruby comments and trim-close tags without spaces' do
    source = "<% x = 1 # 日本語 %><%= Widget-%>\n"

    expect(Prism.parse(described_class.call(source))).to be_success
    expect(skeleton(source)).to include('Widget')
  end
end
