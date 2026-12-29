require 'rubocop'
require 'rubocop/rspec/support'
require_relative '../../../../rubocop/cop/core/step_spacing'

RSpec.describe RuboCop::Cop::Core::StepSpacing, :config do
  it 'registers an offense for a statement that does not use the assignment above it and adds the blank line' do
    expect_offense(<<~RUBY)
      def reconcile
        pending = Intent.pending_for(@provider)
        recover(pending) if pending.any?
        deactivate
        ^^^^^^^^^^ Set a statement that does not use the assignment above it apart with a blank line.
      end

      def self.publish(record)
        document = record.change
        validate!(document)
        record.save!
        ^^^^^^^^^^^^ Set a statement that does not use the assignment above it apart with a blank line.
        document
      end
    RUBY

    expect_correction(<<~RUBY)
      def reconcile
        pending = Intent.pending_for(@provider)
        recover(pending) if pending.any?

        deactivate
      end

      def self.publish(record)
        document = record.change
        validate!(document)

        record.save!
        document
      end
    RUBY
  end

  it 'adds the blank line after a heredoc' do
    expect_offense(<<~RUBY)
      def copy
        count = stream
        insert(<<~SQL, count)
          SELECT 1
        SQL
        finish
        ^^^^^^ Set a statement that does not use the assignment above it apart with a blank line.
      end
    RUBY

    expect_correction(<<~RUBY)
      def copy
        count = stream
        insert(<<~SQL, count)
          SELECT 1
        SQL

        finish
      end
    RUBY
  end

  it 'keeps statements that use an assignment of their step together' do
    expect_no_offenses(<<~RUBY)
      def event(item)
        attributes = normalize(item)
        attributes['metadata'] = { 'payload' => item }
        attributes['provider'] = 'parakey'
        validate!(attributes)
      end
    RUBY
  end

  it 'leaves the statement right under an assignment and guard clauses to the other spacing cops' do
    expect_no_offenses(<<~RUBY)
      def issue
        access_id = request.fetch('access_id')
        canonicalize!
        deliver(access_id)
      end

      def revoke(id)
        grant = find(id)
        lock(grant)
        return if closed?

        grant.revoke
      end
    RUBY
  end

  it 'leaves a run of calls without assignments alone' do
    expect_no_offenses(<<~RUBY)
      def configure(config)
        config.client_id = id
        config.secret = secret
        connect
      end
    RUBY
  end
end
