require 'rubocop'
require 'rubocop/rspec/support'
require_relative '../../../../rubocop/cop/core/absolute_constant_base'

RSpec.describe RuboCop::Cop::Core::AbsoluteConstantBase, :config do
  it 'registers an offense when a path repeats the outermost enclosing segment' do
    expect_offense(<<~RUBY)
      module Queues
        module Conversations
          class Mature
            def call
              Queues::Reporting.flush
              ^^^^^^ Prefix `Queues` with `::` -- it repeats the outermost enclosing namespace segment, so it resolves through the lexical parents first.
            end
          end
        end
      end
    RUBY

    expect_correction(<<~RUBY)
      module Queues
        module Conversations
          class Mature
            def call
              ::Queues::Reporting.flush
            end
          end
        end
      end
    RUBY
  end

  it 'accepts a path that is already anchored' do
    expect_no_offenses(<<~RUBY)
      module Queues
        module Conversations
          class Mature
            def call
              ::Queues::Reporting.flush
            end
          end
        end
      end
    RUBY
  end

  it 'accepts an inner segment, which resolves relatively on purpose' do
    expect_no_offenses(<<~RUBY)
      module Queues
        module Conversations
          class Mature
            def call
              Conversations::FollowUps.flush
            end
          end
        end
      end
    RUBY
  end

  it 'accepts a compact declaration, whose nesting cannot shadow' do
    expect_no_offenses(<<~RUBY)
      class Queues::Conversations::Mature
        def call
          Queues::Reporting.flush
        end
      end
    RUBY
  end

  it 'accepts an unrelated constant' do
    expect_no_offenses(<<~RUBY)
      module Queues
        module Conversations
          class Mature
            def call
              Reservation.first
            end
          end
        end
      end
    RUBY
  end
end
