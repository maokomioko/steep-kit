require_relative 'config'

module SteepKit
  module PatchGuard
    def self.prepend_if_compatible?(target, patch, required_methods:, label:, stderr: $stderr)
      return true if target.ancestors.include?(patch)

      missing = required_methods.reject { |name| target.method_defined?(name) || target.private_method_defined?(name) }
      if missing.any?
        stderr.puts("steep-kit: skipping #{label} patch (#{target} is missing #{missing.join(', ')})")
        return false
      end

      target.prepend(patch)
      true
    end
  end
end
