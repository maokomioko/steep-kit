module SteepKit
  module Boundaries
    HOST = '.'.freeze

    # A constant a file defines: its fully qualified name, the line, and how many trailing segments the header wrote.
    Definition = Data.define(:fqn, :line, :written)

    # A constant name a file mentions, with the lexical scopes (innermost first) it appears in.
    NameReference = Data.define(:kind, :names, :absolute, :scopes, :line)

    FileScan = Data.define(:path, :definitions, :references)

    ResolvedReference = Data.define(:path, :line, :constant, :kind, :from, :to, :owner_path, :public_api) do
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
        when :not_visible then "belongs to #{to}, which is not visible to #{from == HOST ? 'the host' : from}"
        when :undeclared then "belongs to #{to}, which #{from} does not depend on"
        else "is private to #{to} (#{owner_path})"
        end
      end
    end
  end
end
