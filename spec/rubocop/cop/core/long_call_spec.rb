require 'rubocop'
require 'rubocop/rspec/support'
require_relative '../../../../rubocop/cop/core/long_call'

RSpec.describe RuboCop::Cop::Core::LongCall, :config do
  let(:ruby_version) { 3.4 }
  let(:cop_config) do
    {
      'MaxLineLength' => 40,
      'MinArguments' => 3
    }
  end

  it 'puts each argument of a long call on its own line' do
    expect_offense(<<~RUBY)
      row = Avo::ArrivalRow.new(home:, checklist:, tickets:)
                            ^^^ A long call puts one argument per line, with the closing parenthesis on its own line.
    RUBY

    expect_correction(<<~RUBY)
      row = Avo::ArrivalRow.new(
        home:,
        checklist:,
        tickets:
      )
    RUBY
  end

  it 'keeps the chain after the closing parenthesis' do
    expect_offense(<<~RUBY)
      def page
        Searches::Assignments.new.call!(user:, window:, first:).value!
                                  ^^^^^ A long call puts one argument per line, with the closing parenthesis on its own line.
      end
    RUBY

    expect_correction(<<~RUBY)
      def page
        Searches::Assignments.new.call!(
          user:,
          window:,
          first:
        ).value!
      end
    RUBY
  end

  it 'counts positional arguments and a braced hash as one each' do
    expect_offense(<<~RUBY)
      Notifications.deliver(recipient, { kind: 'a', level: 'b' }, now)
                    ^^^^^^^ A long call puts one argument per line, with the closing parenthesis on its own line.
    RUBY

    expect_correction(<<~RUBY)
      Notifications.deliver(
        recipient,
        { kind: 'a', level: 'b' },
        now
      )
    RUBY
  end

  it 'breaks the outer call of a nested pair and leaves a short inner call' do
    expect_offense(<<~RUBY)
      Avo::ArrivalRow.new(home: find(id, a, b), checklist:, tickets:)
                      ^^^ A long call puts one argument per line, with the closing parenthesis on its own line.
    RUBY

    expect_correction(<<~RUBY)
      Avo::ArrivalRow.new(
        home: find(id, a, b),
        checklist:,
        tickets:
      )
    RUBY
  end

  {
    'a call with two arguments' => 'Avo::ArrivalRow.new(reservation:, checklist_of_the_stay:)',
    'a short line' => 'Row.new(home:, checklist:, tickets:)',
    'a call without parentheses' => 'field :home_of_the_arrival, as: :cell, component: component, only_on: :index',
    'a call inside a one-line block' => 'rows.map { |row| Avo::ArrivalRow.new(home: row, checklist:, tickets:) }',
    'a call inside a modifier' => 'return Avo::ArrivalRow.new(home:, checklist:, tickets:) if ready',
    'a call inside a ternary' => 'ready ? Avo::ArrivalRow.new(home:, checklist:, tickets:) : nil',
    'a call in a condition' => "if Avo::ArrivalRow.ready?(home:, checklist:, tickets:)\n  run\nend",
    'a call already on several lines' => "Avo::ArrivalRow.new(home:, checklist:,\n                    tickets:)"
  }.each do |name, source|
    it "leaves #{name}" do
      expect_no_offenses(source)
    end
  end

  it 'leaves a call inside a string' do
    expect_no_offenses(<<~'RUBY')
      "#{Avo::ArrivalRow.new(home:, checklist:, tickets:)}"
    RUBY
  end

  it 'leaves a call with a heredoc argument' do
    expect_no_offenses(<<~RUBY)
      Avo::ArrivalRow.new(home:, checklist:, sql: <<~SQL)
        SELECT 1
      SQL
    RUBY
  end
end
