module SteepKit
  module Boundaries
    # What a path is for the boundary engine, decided in one place: Ruby, an ERB template, a command that is not Ruby
    # (a foreign shebang), or a file the engine cannot read. Discovery, the coverage walk and syntax-error hints ask it.
    class FileKinds
      RUBY_EXTENSIONS = %w[.rb .rake .ru .gemspec .builder .jbuilder .thor .rabl].freeze
      ERB_EXTENSION = '.erb'.freeze
      TEMPLATE_EXTENSIONS = %w[.haml .slim].freeze
      FOREIGN_INTERPRETERS = %w[
        sh bash zsh dash ash ksh csh tcsh fish python pypy perl node nodejs deno bun tsx ts-node php lua luajit awk
        gawk mawk sed expect tclsh osascript pwsh rscript
      ].to_set.freeze
      SHEBANG_BYTES = 1024
      VERSION_SUFFIX = /[\d.]+\z/

      # The first line of `text` (at most SHEBANG_BYTES bytes, no trailing whitespace) when it starts with `#!`.
      def self.shebang(text)
        line = text.to_s.b.byteslice(0, SHEBANG_BYTES)[/\A[^\n]*/]
        line = line.force_encoding(Encoding::UTF_8).scrub.rstrip

        line if line.start_with?('#!')
      end

      def self.erb?(path)
        File.extname(path) == ERB_EXTENSION
      end

      # A base name without an extension (`Gemfile`, `bin/setup`, `.tool`).
      def self.extensionless?(path)
        File.extname(path).empty?
      end

      # The interpreter a shebang names: `env` and its options are skipped, the name is lower-cased and loses a
      # version suffix (`python3.11` is `python`). Empty when the line names none.
      def self.interpreter(shebang)
        words = shebang.delete_prefix('#!').split
        name = File.basename(words.first.to_s)

        name = File.basename(words.drop(1).drop_while { |word| word.start_with?('-') || word.include?('=') }.first.to_s) if name == 'env'

        name = name.downcase
        name.sub(VERSION_SUFFIX, '').then { |bare| bare.empty? ? name : bare }
      end

      def initialize(ruby_extensions: [])
        @ruby_extensions = (RUBY_EXTENSIONS + ruby_extensions.map { |name| ".#{name}" }).to_set.freeze
        @candidates = (@ruby_extensions + [ERB_EXTENSION] + TEMPLATE_EXTENSIONS).freeze
      end

      # :erb, :ruby, :left_out (not Ruby for sure: it names a foreign interpreter) or :other (an extension the engine
      # does not read). The block returns the first line of the file and is only called when the extension is not
      # decisive.
      def kind(path)
        return :erb if self.class.erb?(path)
        return :ruby if @ruby_extensions.include?(File.extname(path))

        shebang = self.class.shebang(yield)
        return :left_out if shebang && FOREIGN_INTERPRETERS.include?(self.class.interpreter(shebang))

        self.class.extensionless?(path) ? :ruby : :other
      end

      # A Ruby or template file: one the scan reads, or one whose language the engine cannot read.
      def candidate?(path)
        @candidates.include?(File.extname(path))
      end
    end
  end
end
