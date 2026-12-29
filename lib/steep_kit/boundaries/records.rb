module SteepKit
  module Boundaries
    HOST = '.'.freeze

    # A constant a file defines: its fully qualified name, the line, written segment count, and definition kind.
    Definition = Data.define(:fqn, :line, :written, :kind)

    # A constant name a file mentions, with the lexical scopes (innermost first) it appears in.
    NameReference = Data.define(:kind, :names, :absolute, :scopes, :line, :exclude, :api_signature)

    # A literal require / require_relative target in a file.
    FileReference = Data.define(:kind, :target, :line)

    FileScan = Data.define(:path, :definitions, :references, :requires)

    ResolvedReference = Data.define(:path, :line, :constant, :kind, :from, :to, :owner_path, :public_api, :api_signature) do
      def cross_package?
        from != to
      end

      def public?
        public_api
      end
    end

    Violation = Data.define(:path, :line, :constant, :kind, :reason, :from, :to, :owner_path) do
      def message
        "#{path}:#{line}: #{constant} #{detail}"
      end

      private

      def detail
        case reason
        when :host then 'belongs to the host, which packages cannot reference'
        when :not_visible then "belongs to #{to}, which is not visible to #{caller_label}"
        when :undeclared then "belongs to #{to}, which #{from} does not depend on"
        when :reopening then "belongs to #{to} and cannot be reopened from #{caller_label}"
        when :public_api_leak then "is private to #{to} (#{owner_path}) and cannot appear in its public API"
        else constant == owner_path ? "is private to #{to}" : "is private to #{to} (#{owner_path})"
        end
      end

      def caller_label
        from == HOST ? 'the host' : from
      end
    end
  end
end
