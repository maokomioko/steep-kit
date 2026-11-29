# SteepKit

Companion toolkit for Ruby applications and gems typed with **inline [RBS](https://github.com/ruby/rbs)** (`# @rbs` / `#:`) and checked by **[Steep](https://github.com/soutaro/steep)**.

The native RBS inline parser reads comments directly from Ruby files, but cannot see what Ruby defines at runtime:
`Data.define` and `Struct.new` members, class-body `alias` / `alias_method`, unannotated literal constants,
`ActiveSupport::Concern`-style `ClassMethods` extensions, dynamic superclasses, or macros such as `attr_json`.
Meanwhile, large repositories adopting Steep incrementally run into silent-donor overhead, high CLI/LSP memory
retention, drifted `rbs_rails` schemas, and runtime/signature drift.

`steep-kit` closes those gaps in four places:

1. **Projected classic RBS (`sig/projected`)** for runtime definitions that need reopenings (`Data.define` / `Struct.new`,
   `alias` / `alias_method`, and opt-in `attr_json`), with incremental `watch` support.
2. **In-memory RBS & Steep enhancements** loaded from your `Steepfile` via `SteepKit::Steep.setup`: literal/record
   constant inference, value-class and dynamic superclasses, opt-in mixin runtime contracts, plus Steep performance and
   memory optimizations (signature-only donor groups, path-indexed signature lookups, completed-typing compaction).
3. **A single pre-push / CI gate (`steep-kit`)** that keeps `rbs_collection` installed from its lockfile, lints inline
   grammar pitfalls, checks every literal key access against record-typed constants across the whole workspace with
   Rubydex, and enforces `sig/projected` freshness.
4. **Optional developer tooling**: `steep-kit fast` for targeted Steep body checks, deterministic scratch-DB
   `rbs_rails` regeneration and ActiveRecord post-processing, and `SteepKit::Runtime` for runtime RBS verification in
   test suites.

Every opinionated or framework-specific convention is **off by default** and enabled explicitly in configuration.

## Installation

Add `steep-kit` to a dedicated Gemfile group (excluded from production images via `BUNDLE_WITHOUT`):

```ruby
group :typecheck do
  gem 'steep-kit', require: false
  gem 'steep', require: false      # Steepfile integration & `steep-kit fast`
  gem 'listen', require: false     # optional: `steep-kit watch`
  gem 'rbs_rails', require: false  # optional: `steep-kit rbs-rails`
end
```

Requires **Ruby 3.3+**. Runtime dependencies are `prism`, `rbs (~> 4.2.0)`, and `rubydex (~> 0.4.0)`.

## Quickstart

### 1. Create a config file

`steep-kit` looks for `.steep-kit.yml` (ideal for gems), `config/steep_kit.yml`, or `config/steep-kit.yml`:

```yaml
# .steep-kit.yml
signature_paths:
  - lib
```

For an application adopting Steep incrementally, split `signature_paths` into fully diagnosed `checked_paths` and
silent donor paths (anything in `signature_paths` not covered by `checked_paths`):

```yaml
# config/steep_kit.yml
signature_paths:
  - app/constants
  - app/models
  - app/actions

checked_paths:
  - app/constants
  - app/actions
```

When `checked_paths` is omitted, it defaults to `signature_paths`.

### 2. Wire your `Steepfile`

```ruby
require 'steep_kit/steep'

STEEP_KIT = SteepKit::Steep.setup(root: __dir__)

target :app do
  implicitly_returns_nil!

  signature 'sig/handwritten'
  signature 'sig/rbs_rails'
  signature STEEP_KIT.projected_root

  STEEP_KIT.checked_paths.each { |path| check path, inline: true }

  if STEEP_KIT.donor_paths.any?
    group :donors do
      STEEP_KIT.donor_paths.each { |path| check path, inline: true }
      STEEP_KIT.checked_paths.each { |path| ignore path, inline: true }

      configure_code_diagnostics(Steep::Diagnostic::Ruby.silent)
    end
  end
end
```

`SteepKit::Steep.setup` pins `Encoding.default_external` to UTF-8 (preventing crashes on non-ASCII bytes under POSIX
locales), loads your config, registers active conventions, and installs only the enabled Steep patches.

### 3. Run the gate and Steep

```sh
bundle exec steep-kit generate  # write sig/projected
bundle exec steep-kit           # run the gate
bundle exec steep check         # full Steep signature + body check
```

## CLI Commands

Run from the repository root:

```sh
bundle exec steep-kit                                  # run enabled gate stages
bundle exec steep-kit generate                         # write projected RBS files
bundle exec steep-kit watch                            # regenerate projections on file changes
bundle exec steep-kit fast [--group=NAME] [-j N] ...   # fast body check (--validate=skip)
bundle exec steep-kit rbs-rails [Model ...]            # regenerate sig/rbs_rails via scratch DB
bundle exec steep-kit --version                        # print version
```

- **`steep-kit` (the gate):** runs enabled stages over one shared parse and stops on the first failure:
  1. `rbs-collection` — checks `rbs_collection.lock.yaml` availability and installs from the lockfile if missing (skipped automatically when `rbs_collection.yaml` is absent).
  2. `lint-inline` — reports native inline parser diagnostics plus inline grammar pitfalls (`SingletonClassDef`, `SingletonClassMember`, `ValueClassBlockDef`, and configured `RequiredMethodType` rules).
  3. `lint-constant-access` — indexes the workspace with Rubydex and verifies every literal `[]` / `fetch` symbol key on record-typed constants (including one-hop constant aliases), even outside `checked_paths`.
  4. `sig/projected` freshness — fails with changed, missing, and stale paths if the committed tree differs from `generate`.
- **`steep-kit fast`:** runs `steep check --no-daemon --validate=skip` for rapid feedback on Ruby bodies. Rejects bare directories with a glob hint and fails if a pattern selects zero Ruby bodies (instead of silently passing). Defaults to `STEEP_JOBS` (or `2`) workers and `steep.fast_group` if configured.

## Default Behavior (Standard Ruby)

These behaviors are enabled by default and require no convention config:

### Value classes (`Data.define` / `Struct.new`)

- `class Price < Data.define(:amount, :currency)` and `class Row < Struct.new(:key)` are parsed as `< ::Data` and
  `< ::Struct[untyped]` without `NonConstantSuperClassName`.
- `Guest = Data.define(:name, :email)` inside a class or module body projects `class Guest < ::Data` (and suppresses
  the colliding constant declaration).
- Splatted member arrays (`*FIELDS`) resolve lexically from symbol-array constants in the file.
- A typed `#initialize` in the class body or any reopening types the projected readers/accessors and `self.new`.
- Explicit member definitions and explicit `def self.new` are never overwritten.
- `lint-inline` flags `def` inside `Data.define(...) { ... }` / `Struct.new(...) { ... }` blocks (`[ValueClassBlockDef]`),
  since RBS inline neither types nor checks those methods.

### Class-body aliases (`alias` / `alias_method`)

- Class-body `alias new_name old_name` and `alias_method :new_name, :old_name` are projected into `sig/projected`.
- Place `# @rbs skip` above an alias whose target is dynamic (`delegate`, `define_method`) to skip projection without
  triggering `UnusedInlineAnnotation`.

### Literal & record constant inference

Unannotated pure-literal constants are typed in memory for Steep, LSP, and `lint-constant-access`:

```ruby
module Billing
  CURRENCIES = %w[EUR USD].freeze       # ::Array[::String]
  FEES = { card: 0.014, invoice: 29 }   # { card: ::Float, invoice: ::Integer }
  LIMITS = (1..30)                      # ::Range[::Integer]
  FALLBACK = FEES                       # { card: ::Float, invoice: ::Integer }
end
```

- Symbol-keyed hash literals become RBS **records**, so `FEES[:card]` stays non-nil under `implicitly_returns_nil!` and
  unknown literal keys (`FEES[:cash]`) fail `lint-constant-access` across the entire workspace.
- Sibling constant references and trailing `#:` annotations (with absolute type names inside namespaces) resolve
  lexically to a fixed point; cycles stay `untyped`.
- An explicit trailing `#:` annotation always wins.

### Inline grammar lint (`lint-inline`)

- **`[SingletonClassDef]` / `[SingletonClassMember]`:** RBS inline misfiles declarations inside `class << self` as
  instance members or constants of the enclosing class. Write `def self.name`, and move attributes/mixins/constants out
  or mark them `# @rbs skip`.
- **`[ValueClassBlockDef]`:** move methods out of `Data.define`/`Struct.new` blocks into a `class Name < Data.define(...)` body.

### Steep performance & memory optimizations

Enabled by default via `SteepKit::Steep.setup` (each individually opt-outable under `steep:`):

- **`signature_only_donors`:** groups configured with `Steep::Diagnostic::Ruby.silent` are validated as signatures only
  during CLI `steep check`, avoiding wasted body type-checking on donor files.
- **`index_signatures`:** indexes `RBS::Environment` sources, constants, and globals by path (avoiding repeated linear
  scans) and reuses `factory.type_name_resolver` across validators and type assertions.
- **`compact_completed_typing`:** compacts finished `Steep::Typing` graphs to diagnostics, call counts, and (in editor
  LSP processes) source indexes, preventing old environments from being retained in memory.

Every Steep patch checks that the expected Steep methods exist before prepending; if an unsupported Steep version
changes internals, `steep-kit` skips the patch with a warning instead of crashing.

---

## Formalized Conventions (Opt-in Settings)

All architecture, macro, and framework conventions below are **disabled / empty by default**. Enable only what your
project uses.

### 1. Third-party macro projections (`projections:`)

```yaml
projections:
  data_structs: true   # default: true
  aliases: true        # default: true
  attr_json: true      # default: false — opt-in
```

When `attr_json: true` is enabled, `attr_json` declarations project typed readers, writers, and boolean predicates:

- `:string` / `:text` -> `::String`, `:integer` / `:big_integer` -> `::Integer`, `:float` -> `::Float`,
  `:boolean` -> `bool`, `:datetime` -> `::ActiveSupport::TimeWithZone`, `:date` -> `::Date`,
  `:decimal` -> `::BigDecimal`, `Model.to_type` -> `Model`; anything else -> `untyped`.
- Readers are nilable unless `default:` is non-nil or `array: true` (which defaults to `[]`).
- Boolean predicates (`flag?`) are emitted except inside `AttrJson::Model`, which defines none.

### 2. Mixin runtime contracts (`mixins:`)

Many Ruby patterns dynamically install class methods, aliases, or nested classes when a module is included or a base
class is inherited. `mixins:` lets you declare those contracts so Steep sees them in memory without committing
boilerplate reopenings.

#### `mixins.class_methods` — `ActiveSupport::Concern` / `ClassMethods` convention

```yaml
mixins:
  class_methods:
    - Lockable                                          # `include Lockable` -> `extend ::Lockable::ClassMethods`
    - { include: Trackable, extend: Trackable::DSL }    # explicit class-methods module name
```

Whenever a class or module includes the named mixin (and does not already explicitly `extend` it), Steep sees the
corresponding `extend` declaration.

#### `mixins.aliases` — command / operation alias convention

```yaml
mixins:
  aliases:
    - for: Operations::Base
      alias: call!
      to: call
      require_typed: true
```

- Matches any class or module that `include`s `for`, or any class that inherits from `for` (relative names resolve
  lexically in the enclosing namespace).
- Infers `alias call! call` in memory unless the class defines `call!` itself, so `call!` automatically inherits the
  exact inline signature of `#call`.
- When `require_typed: true`, `lint-inline` reports `[RequiredMethodType]` whenever a matching class defines `#call`
  without an inline type annotation.

#### `mixins.nested_classes` — generated nested class convention (e.g. async workers)

```yaml
mixins:
  nested_classes:
    - for: Operations::Async
      name: Worker
      include:
        - Sidekiq::Job
      extend:
        - Sidekiq::Job::ClassMethods
    - for: Custom::Async
      name: Worker
      superclass: Custom::Async::Job
```

- When a class includes (or inherits from) `for`, Steep sees a nested `class Worker` with the configured superclass,
  `include`s, and `extend`s.
- An explicit `class Worker` in the source merges cleanly with the inferred superclass/mixins; an explicit `Worker`
  constant or class alias is left untouched.

### 3. Dynamic superclasses (`superclasses:`)

```yaml
superclasses:
  Engine.record_base: ApplicationRecord
```

Maps a superclass expression written as a method call (`class Entry < Engine.record_base`) to the constant class it
returns, avoiding `NonConstantSuperClassName` diagnostics while keeping the class body typed.

### 4. Gate & Steep settings (`checks:`, `steep:`, `projected_root:`)

```yaml
projected_root: sig/projected  # default: sig/projected

checks:
  rbs_collection: true         # default: true
  lint_inline: true            # default: true
  lint_constant_access: true   # default: true
  projected_freshness: true    # default: true

steep:
  literal_constants: true      # default: true
  value_classes: true          # default: true
  alias_skip: true             # default: true
  signature_only_donors: true  # default: true
  index_signatures: true       # default: true
  compact_completed_typing: true # default: true
  fast_group: app              # default: nil (optional default `--group` for `steep-kit fast`)
```

### 5. Optional `rbs_rails` integration (`rbs_rails:`)

`steep-kit rbs-rails [Model ...]` regenerates `sig/rbs_rails` deterministically from your committed schema
(`db/schema.rb` or `db/structure.sql`) using a purged scratch database rather than a drifted development database.

In a Rails app, require the rake task (rescued for production bundles that exclude `:typecheck`):

```ruby
# lib/tasks/rbs.rake
begin
  require 'steep_kit/rbs_rails_tasks'
rescue LoadError
  # production images exclude the typecheck group
end
```

Configure optional post-processing in `.steep-kit.yml` / `config/steep_kit.yml`:

```yaml
rbs_rails:
  postgres_arrays: true        # default: true — wrap PG array columns in ::Array[T]
  custom_type_rbs_type: true   # default: true — honor #rbs_type on custom ActiveRecord::Type subclasses
  pure_nilable_readers: true   # default: true — annotate nilable attribute/association readers with %a{pure}
  scratch_suffix: _rbs_scratch # default: _rbs_scratch
```

- **Custom `#rbs_type` protocol:** if a custom `ActiveRecord::Type::Value` defines `def rbs_type = '::MyApp::PlainTime'`,
  the post-processor rewrites the attribute's reader and writer while preserving column optionality.
- **`%a{pure}` trade-off (`pure_nilable_readers`):** marking nilable ActiveRecord column/association readers `%a{pure}`
  allows Steep to narrow `record.user.name if record.user` without repetitive local assignments, assuming the attribute
  is not mutated mid-branch. Set `pure_nilable_readers: false` if you prefer strict flow typing.
- **Non-Rails ActiveRecord apps (Hanami, Sinatra, engines):** `SteepKit::RbsRailsPostprocess` has zero Rails dependency
  and can be called directly:

```ruby
require 'steep_kit/rbs_rails_postprocess'

result = SteepKit::RbsRailsPostprocess.new(model).call(RbsRails::ActiveRecord.class_to_rbs(model))
```

---

## Runtime Type Checking (`steep_kit/runtime`)

Verify your inline RBS signatures against real values during test runs using `RBS::Test::Tester`:

```ruby
# spec/support/rbs_runtime.rb
require 'steep_kit/runtime'

SteepKit::Runtime.install(root: File.expand_path('../..', __dir__)) if ENV['RBS_RUNTIME']
```

Run tests with:

```sh
# Raise on first type mismatch (with recursive nested path diagnostics):
RBS_RUNTIME=1 RBS_TEST_TARGET='Billing::*' bundle exec rspec

# Or log all mismatches to JSONL without failing the suite:
RBS_RUNTIME=report RBS_TEST_TARGET='Billing::*' RBS_RUNTIME_LOG=tmp/rbs_runtime.jsonl bundle exec rspec
```

What `SteepKit::Runtime` adds over raw `rbs/test`:

- Loads inline RBS from `signature_paths` alongside `sig/` directories automatically (override with `RBS_TEST_OPT`,
  `signature_dirs:`, or `libraries:`).
- Pinpoints nested record, tuple, array, and hash mismatches (`return[:items][1]: expected ::String, given Integer 42`).
- Fixes prepended method-chain ownership, `ruby2_keywords` hash checks, and setter (`foo=`) return semantics.
- Automatically tolerates `RSpec::Mocks` doubles (configurable via `unchecked_classes:`), and when loaded, accepts
  `ActiveSupport::TimeWithZone` as `::Time` and `ActiveRecord::Relation` / `CollectionProxy` covariantly.

---

## Compatibility

- Tested on **Ruby 3.3, 3.4, and 4.0**
- Tested against **RBS 4.2.x**, **Steep 2.1.x**, and **Rubydex 0.4.x**
- Inline parser patches target RBS 4.2 internals (pinned at `~> 4.2.0` in the gemspec). Steep patches are version-guarded
  and individually disableable under `steep:`.

## Development & Benchmarks

```sh
bundle install
bundle exec rake        # RSpec + RuboCop
bundle exec rake build  # pkg/steep-kit-<version>.gem
```

Reproducible host CPU, RSS, watch, and LSP retention benchmarks live in [bench/README.md](bench/README.md).

## Acknowledgements

`steep-kit` is a companion layer built on top of the Ruby static typing ecosystem and would not exist without the work
of its creators and maintainers:

- **[RBS](https://github.com/ruby/rbs)** and **[Steep](https://github.com/soutaro/steep)** — created by
  **[Soutaro Matsumoto](https://github.com/soutaro)** and contributors. Everything in `steep-kit` builds directly on
  RBS's inline signature grammar, type environment, and runtime tester, and on Steep's type checker and language server.
- **[rbs_rails](https://github.com/pocke/rbs_rails)** — created by
  **[Masataka Pocke Kuwabara](https://github.com/pocke)** and contributors, powering ActiveRecord signature generation.
- **[Rubydex](https://github.com/Shopify/rubydex)** — by **Shopify**, powering workspace-wide constant and reference
  checks.
- **[Prism](https://github.com/ruby/prism)** — by the **Ruby** developers, powering Ruby AST parsing.

## License

MIT License — originally authored by Mike Eirih. See [LICENSE.md](LICENSE.md).
