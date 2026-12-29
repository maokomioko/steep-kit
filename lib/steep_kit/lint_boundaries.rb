require_relative 'boundaries'

module SteepKit
  # Report analysis errors before judging references. Packages declare dependencies;
  # the host needs no manifest but must still respect privacy and visibility.
  class LintBoundaries
    def initialize(config:, stdout: $stdout, stderr: $stderr)
      @config = config
      @stdout = stdout
      @stderr = stderr
    end

    def run
      analysis = Boundaries.analyze(@config)
      return report_failure(analysis) unless analysis.ok?

      @stdout.puts(success(analysis))
      0
    end

    private

    def success(analysis)
      references = analysis.cross_package_references.size
      line = "lint-boundaries: #{references} cross-package references respect the boundaries of #{analysis.packages.names.size} packages"

      left_out = analysis.left_out.size
      return line if left_out.zero?

      "#{line} (#{left_out == 1 ? '1 file' : "#{left_out} files"} with a non-Ruby shebang left out)"
    end

    def report_failure(analysis)
      analysis.errors.any? ? report_errors(analysis.errors) : report_violations(analysis.violations)
    end

    def report_errors(errors)
      report("#{errors.size} error(s)", errors)
    end

    def report_violations(violations)
      report("#{violations.size} violation(s)", violations.map(&:message))
    end

    def report(heading, lines)
      @stderr.puts("lint-boundaries: #{heading}:")
      lines.each { |line| @stderr.puts("  #{line}") }
      1
    end
  end
end
