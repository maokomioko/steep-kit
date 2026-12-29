module RuboCop
  module Cop
    module Core
      class ValueClass < Base
        MSG = 'Pass a hash, call the record or service that owns the data, or keep the state in the class that ' \
          'uses it; a value with behaviour of its own is a plain class.'.freeze
        RESTRICT_ON_SEND = %i[define].freeze

        def_node_matcher :data_define?, '(send (const {nil? cbase} :Data) :define ...)'

        def on_send(node)
          add_offense(node) if data_define?(node)
        end
      end
    end
  end
end
