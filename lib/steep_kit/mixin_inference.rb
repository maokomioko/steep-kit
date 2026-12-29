require 'rbs'
require_relative 'concern_class_methods'
require_relative 'config'
require_relative 'conventions'
require_relative 'rbs_builder'

module SteepKit
  # Projects configured runtime mixin conventions into each RBS environment
  # without committed reopenings. Every emitted name is absolute because Steep
  # re-resolves incrementally (`resolve_type_names(only: changed)`).
  module MixinInference
    extend self

    def install!
      target = RBS::Environment
      target.prepend(EnvironmentPatch) unless target.ancestors.include?(EnvironmentPatch)
    end

    def conventions
      Conventions.current
    end

    def inferred_members(members, super_class = nil)
      inferred_aliases(members, super_class) + class_method_extensions(members)
    end

    def inferred_aliases(members, super_class = nil)
      seen = Set.new
      matching_aliases(members, super_class).filter_map do |rule|
        next if explicit_instance_member?(members, rule.alias_name) || !seen.add?(rule.alias_name)

        RbsBuilder.alias_member(rule.alias_name, rule.target_name)
      end
    end

    def matching_aliases(members, super_class = nil)
      conventions.aliases.select { |rule| matches_target?(rule.on, members, super_class) }
    end

    def class_method_extensions(members)
      seen = Set.new
      conventions.class_methods.filter_map do |rule|
        next unless included?(members, rule.mixin) && !extended?(members, rule.extension) && seen.add?(rule.extension)

        RbsBuilder.extend_member(rule.extension)
      end
    end

    def matching_nested_classes(members, super_class = nil)
      conventions.nested_classes.select { |rule| matches_target?(rule.on, members, super_class) }
    end

    def nested_class_decl(rule, name = rule.name)
      members = [
        *rule.includes.map { |mod| RbsBuilder.include_member(mod) },
        *rule.extends.map { |mod| RbsBuilder.extend_member(mod) }
      ]

      RbsBuilder.class_decl(name, members, super_class: rule.superclass)
    end

    def included?(members, module_name)
      includes_any?(members, name_forms(module_name))
    end

    def extended?(members, module_name)
      mixes_in?(
        members,
        name_forms(module_name),
        RBS::AST::Members::Extend,
        RBS::AST::Ruby::Members::ExtendMember
      )
    end

    def includes_known_mixin?(members)
      known_mixins.any? { |name| included?(members, name) }
    end

    def known_mixins
      [
        *conventions.class_methods.map(&:mixin),
        *conventions.aliases.map(&:on),
        *conventions.nested_classes.map(&:on)
      ].uniq
    end

    def known_leaves
      known_mixins.to_set { |name| name.split('::').last.to_sym }
    end

    def known_superclasses
      [*conventions.aliases.map(&:on), *conventions.nested_classes.map(&:on)].uniq
    end

    def known_superclass?(super_class)
      known_superclasses.any? { |name| name_forms(name).include?(super_class) }
    end

    def matches_target?(target_name, members, super_class = nil)
      included?(members, target_name) || (super_class && name_forms(target_name).include?(super_class))
    end

    private

    def explicit_instance_member?(members, name)
      members.any? do |member|
        case member
        when RBS::AST::Members::Alias
          member.instance? && member.new_name == name
        when RBS::AST::Members::MethodDefinition, RBS::AST::Ruby::Members::DefMember
          member.instance? && member.name == name
        else
          false
        end
      end
    end

    def includes_any?(members, names)
      mixes_in?(members, names, RBS::AST::Members::Include, RBS::AST::Ruby::Members::IncludeMember)
    end

    def mixes_in?(members, names, classic_class, inline_class)
      members.any? do |member|
        case member
        when classic_class then names.include?(member.name)
        when inline_class then names.include?(member.module_name)
        end
      end
    end

    def name_forms(module_name)
      @name_forms ||= Hash.new do |forms, name|
        type_name = RBS::TypeName.parse(name)
        forms[name] = Set[type_name.absolute!, type_name.relative!].freeze
      end
      @name_forms[module_name]
    end

    module EnvironmentPatch
      # Steep unloads changed files before re-resolving; drop stale reopenings too.
      def unload(paths)
        super([*paths, MixinInference::Installer::BUFFER_NAME])
      end

      def resolve_type_names(...)
        MixinInference::Installer.new(self).call unless MixinInference.conventions.empty_mixins? && !Config.steep_settings.concern_class_methods

        super
      end
    end
  end
end

require_relative 'mixin_inference/installer'

SteepKit::MixinInference.install!
