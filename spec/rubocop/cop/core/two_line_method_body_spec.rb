require 'rubocop'
require 'rubocop/rspec/support'
require_relative '../../../../rubocop/cop/core/two_line_method_body'

RSpec.describe RuboCop::Cop::Core::TwoLineMethodBody, :config do
  it 'registers an offense for a blank line between two one-line statements and joins them' do
    expect_offense(<<~RUBY)
      def self.parse(param)
        route_key, id = param.to_s.split(':', 2)

        find_about(route_key, id)
        ^^^^^^^^^^^^^^^^^^^^^^^^^ A method of two one-line statements keeps them together, without a blank line.
      end
    RUBY

    expect_correction(<<~RUBY)
      def self.parse(param)
        route_key, id = param.to_s.split(':', 2)
        find_about(route_key, id)
      end
    RUBY
  end

  it 'registers an offense in an instance method before the final value' do
    expect_offense(<<~RUBY)
      def domain_options
        labels = keys.index_with { |key| domain_option_label(key) }

        labels.sort_by(&:last).to_h
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^ A method of two one-line statements keeps them together, without a blank line.
      end
    RUBY

    expect_correction(<<~RUBY)
      def domain_options
        labels = keys.index_with { |key| domain_option_label(key) }
        labels.sort_by(&:last).to_h
      end
    RUBY
  end

  it 'keeps a trailing comment on the first statement' do
    expect_offense(<<~RUBY)
      def changed?(action)
        changes = action.attachment_changes #: ::Hash[::String, untyped]

        changes.any?
        ^^^^^^^^^^^^ A method of two one-line statements keeps them together, without a blank line.
      end
    RUBY

    expect_correction(<<~RUBY)
      def changed?(action)
        changes = action.attachment_changes #: ::Hash[::String, untyped]
        changes.any?
      end
    RUBY
  end

  it 'accepts two statements already together' do
    expect_no_offenses(<<~RUBY)
      def call(record:)
        record.touch
        Success(record)
      end
    RUBY
  end

  it 'accepts three statements' do
    expect_no_offenses(<<~RUBY)
      def call(record:)
        record.touch

        notify(record)
        Success(record)
      end
    RUBY
  end

  it 'accepts a statement that spans lines' do
    expect_no_offenses(<<~RUBY)
      def row
        attributes = {
          id: 1
        }

        attributes.merge(name: 'x')
      end
    RUBY
  end

  it 'accepts a guard clause before the final value' do
    expect_no_offenses(<<~RUBY)
      def label
        return if hidden?

        name
      end
    RUBY
  end

  it 'accepts super set apart' do
    expect_no_offenses(<<~RUBY)
      def initialize(...)
        super

        @ready = false
      end
    RUBY
  end

  it 'accepts an instance variable assignment before a call' do
    expect_no_offenses(<<~RUBY)
      def call(user:)
        @user = user

        ApplicationRecord.transaction { record! }
      end
    RUBY
  end

  it 'accepts a comment between the statements' do
    expect_no_offenses(<<~RUBY)
      def total
        sum = items.sum(&:price)

        # rubocop:disable Style/Example
        sum.round
      end
    RUBY
  end

  it 'accepts a heredoc statement' do
    expect_no_offenses(<<~RUBY)
      def sql
        text = <<~SQL
          SELECT 1
        SQL

        text.squish
      end
    RUBY
  end

  it 'accepts a body with a rescue' do
    expect_no_offenses(<<~RUBY)
      def fetch
        value = read

        value.to_i
      rescue KeyError
        0
      end
    RUBY
  end
end
