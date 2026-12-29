require 'rubocop'
require 'rubocop/rspec/support'
require_relative '../../../../rubocop/cop/core/value_class'

RSpec.describe RuboCop::Cop::Core::ValueClass, :config do
  it 'registers an offense for a class that inherits from Data.define' do
    expect_offense(<<~RUBY)
      class Price < Data.define(:amount, :currency)
                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Pass a hash, call the record or service that owns the data, or keep the state in the class that uses it; a value with behaviour of its own is a plain class.
      end
    RUBY
  end

  it 'registers an offense for a constant assigned from ::Data.define' do
    expect_offense(<<~RUBY)
      Guest = ::Data.define(:name, :email)
              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Pass a hash, call the record or service that owns the data, or keep the state in the class that uses it; a value with behaviour of its own is a plain class.
    RUBY
  end

  it 'accepts a hash literal' do
    expect_no_offenses(<<~RUBY)
      row = { number: 1, amount: 100 }
    RUBY
  end

  it 'accepts a namespaced constant named Data' do
    expect_no_offenses(<<~RUBY)
      Reports::Data.define(:rows)
    RUBY
  end
end
