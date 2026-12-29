require 'prism'
require 'rbs'
require_relative '../rbs_builder'
require_relative '../source_analysis'
require_relative '../visibility'

module SteepKit
  module Passes
    # Opt-in pass for ActionMailer subclasses: projects class-level dispatch
    # methods (`def self.<action>: (...) -> ::ActionMailer::MessageDelivery`)
    # from public instance methods.
    class ActionMailer
      BASE_MAILERS = %w[ActionMailer::Base ApplicationMailer].freeze
      DELIVERY = RbsBuilder.parse_type('::ActionMailer::MessageDelivery').freeze

      def call(analysis, project)
        mailers = project.descendants_of(BASE_MAILERS)
        analysis.prism_namespaces.filter_map do |namespace|
          next unless namespace.node.is_a?(Prism::ClassNode) && mailers.include?(SourceAnalysis.qualified_name(namespace.segments))

          members = action_members(namespace, project)
          Contribution.new(segments: namespace.segments, members:) unless members.empty?
        end
      end

      private

      def action_members(namespace, project)
        declared = project.inline_members_at(namespace.segments)
        defined_singletons = Passes.singleton_def_names(declared).to_set
        visibilities = Visibility.instance_visibilities(namespace.node)

        Passes.instance_defs(declared).filter_map do |member|
          next unless visibilities[member.name] == :public && !defined_singletons.include?(member.name)

          RbsBuilder.method_definition(
            member.name,
            kind: :singleton,
            overloads: delivery_overloads(member)
          )
        end
      end

      def delivery_overloads(member)
        member.overloads.map do |overload|
          updated = overload.method_type.update(type: overload.method_type.type.update(return_type: DELIVERY), location: nil)
          RBS::AST::Members::MethodDefinition::Overload.new(method_type: updated, annotations: overload.annotations)
        end
      end
    end
  end
end
