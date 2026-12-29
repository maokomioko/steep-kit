require 'rubocop'
require 'rubocop/rspec/support'
require_relative '../../../../rubocop/cop/core/guard_clause_spacing'

RSpec.describe RuboCop::Cop::Core::GuardClauseSpacing, :config do
  let(:cop_config) { { 'GuardMethods' => %w[halt error!] } }

  it 'registers an offense for a guard clause or a guard method right after a call and adds the blank line' do
    expect_offense(<<~RUBY)
      def handle(request, response)
        authorize!(request)
        halt 404 unless record
        ^^^^^^^^^^^^^^^^^^^^^^ Set a guard clause apart from the statement before it with a blank line.

        render(record)
      end

      def reverse(payment)
        lock(payment)
        error! 'Bank refunds exceed the payment' if payment.overrefunded?
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Set a guard clause apart from the statement before it with a blank line.
        return if payment.reversed?

        reverse_postings(payment)
      end
    RUBY

    expect_correction(<<~RUBY)
      def handle(request, response)
        authorize!(request)

        halt 404 unless record

        render(record)
      end

      def reverse(payment)
        lock(payment)

        error! 'Bank refunds exceed the payment' if payment.overrefunded?
        return if payment.reversed?

        reverse_postings(payment)
      end
    RUBY
  end

  it 'keeps a guard clause under another guard clause or an assignment, and leaves two one-line statements alone' do
    expect_no_offenses(<<~RUBY)
      def handle(records:)
        return error(:select_one) unless records.one?
        return error(:closed) if records.first.closed?

        @record = records.first
        return if @record.synced?

        dates = sync_dates(@record) if sync?
        return if dates.nil?

        sync(dates)
      end

      def synced(record)
        touch(record)
        return if record.synced?
      end
    RUBY
  end
end
