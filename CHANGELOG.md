# Changelog

All notable changes to `steep-kit` are documented here, focusing on what changed and the problems driving each
release.

## 0.3.0 (2026-12-29)

Strict package boundaries without Packwerk.

- **`steep-kit lint-boundaries` and the `boundaries:` section:** modular monoliths can now enforce declared
  dependencies, public APIs, `visible_to` visibility, non-reopening of foreign constants (declaring a new class or
  module inside a foreign namespace is nesting and stays allowed with a declared dependency on a public namespace;
  adding members to the constant, or an empty reopening, is not), and public inline-RBS API
  encapsulation (no private types leaking in public signatures) from plain `package.yml` files, with no app boot and no
  autoload-root list to keep in sync. A Prism scan resolves every constant a file mentions (including superclasses,
  reopened classes and singleton definitions on foreign constants (`def Widget.name`, `class << Widget`), inline RBS `# @rbs`/`#:`/`#[...]` type annotations, `class_name:`/`source_type:`, `constantize` and
  `const_get`/`const_set` literals (symbols included, surrounding whitespace stripped), inferred associations
  including `with_options` and `through:`/`source:`, cross-package `require_relative`/`require`, and ERB templates) to the file that owns it, using what files define.
  Pure-packs repositories with no host code can set `host: []`. Everything is strict by construction: manifest and graph
  mistakes, dependency cycles, duplicate owners, unparsable files, source patterns that match no file (a directory does
  not count), unscanned packages, misspelled `host` entries and unreadable or escaping sources/manifests/inflections are
  errors, and any violation exits non-zero. Packwerk users: `package.yml` accepts only `dependencies` and `visible_to`,
  and `package_todo.yml` is not read (see the README).
- **Which files are read:** `.erb` is the ERB skeleton; `.rb .rake .ru .gemspec .builder .jbuilder .thor .rabl` and the
  extensions of the new `boundaries.ruby_extensions` are Ruby; any other extension a `sources` pattern matches is an
  error, aggregated per extension with a count and three example files, so `.sh`, `.sql`, `.md`, `.haml` or `.slim`
  cannot be skipped by accident (narrow the pattern, `exclude` them, or list the extension). A file whose first line is
  a shebang naming a foreign interpreter (`sh`, `bash`, `python`, `node`, ... a closed list, `env` and its options
  understood) is left out, with or without an extension, and counted in the success line and in `Analysis#left_out`;
  an extensionless file with any other shebang (`ruby`, `rails`, `rake`, `bundle`, ...) or none is Ruby, and a syntax
  error in it names the shebang. A file reached through a symlink (file or directory) that is also matched is scanned
  once under the real path; a symlinked YAML file in `yaml_references` follows the same rule.
- **Coverage:** every Ruby, ERB, Haml or Slim file under a package or host directory must be scanned, left out or
  excluded (a symlink to such a file counts as one), and a symlinked directory there must be read through a pattern or excluded; otherwise the run fails with
  one error per package or host directory (dot directories included). The default `app` and `lib` host entries may be
  absent; a host entry you write must exist.
- **Stray manifests:** a `package.yml` at the repository root, or in a directory above a scanned file that no
  `boundaries.packages` pattern matches, is an error instead of being ignored.
- **YAML references:** `boundaries.yaml_references` (`files` patterns plus `keys`, a mapping of key to owner
  patterns) makes the constant paths written under those keys in YAML files (schedules, routing tables, registries)
  references of kind `:yaml`, judged like any other reference from the package that contains the file, or the host.
  Names are resolved exactly (no trimming) against what scanned files own: a name nothing owns and a name defined
  outside the patterns of its key are violations. A value that is not a constant path, an alias, an alias used as a key,
  a configured key that appears nowhere, patterns that match nothing and YAML syntax errors are errors. `:job:` keys
  are read, merge keys at the anchor, and `exclude` applies to YAML files.
- **`require` and other checks:** a plain `require 'x/y'` is resolved under the `lib` roots (`lib`, `<package>/lib`,
  `<package>/<public_path>/lib`), never against the repository root; a repeated top-level key in `package.yml`, a file
  nested too deeply to analyze and a failing `boundaries.inflections` file (loaded once, before the scan, with the
  first line of its error only) are errors; the errors of one file are listed by line. `Analysis#ok?` is true when
  there are no errors and no violations.
- **Gate integration:** `steep-kit` runs the check right after the RBS collection step when `boundaries:` is
  configured; set `checks.lint_boundaries: false` to skip it. `SteepKit::Boundaries.analyze(config)` exposes the
  errors, violations and resolved references for scripts.

## 0.2.1 (2026-12-28)

Follow-up fix for `ActiveSupport::Concern` files included in `checked_paths`.

- **Typecheck `class_methods` blocks inside checked concerns:** `0.2.0` routed `class_methods do ... end` definitions
  into nested `ClassMethods` modules so callers could see them, but Steep still checked the block body against the
  outer concern module when the concern itself was checked. Steep now evaluates those blocks in the `ClassMethods`
  context (under `steep.concern_class_methods`), eliminating false-positive `UndeclaredMethodDefinition` and
  `NoMethod` errors inside concerns.

## 0.2.0 (2026-12-28)

Major usability release driven by real-world Rails monoliths, modular Packwerk/Hanami apps, and inline-typed gems:
removes recurring handwritten RBS/YAML boilerplate, supports publishing classic gem signatures from inline sources,
catches shadowed type names, and closes common `rbs_rails` gaps.

### Less boilerplate for Ruby & Rails idioms

Inline RBS previously required handwritten stub files or YAML rules for everyday Ruby and Rails patterns:

- **Implicit parent namespaces (`steep.implicit_namespaces`, on by default):** Zeitwerk-style compact declarations
  (`class Avo::Actions::Users::Create`) no longer require a handwritten `namespaces.rbs` file — missing parent
  `module` declarations are synthesized in memory from Ruby sources while typos in classic `.rbs` files still fail.
- **Automatic `ActiveSupport::Concern` class methods (`steep.concern_class_methods`, on by default):** Eliminates
  manual `mixins.class_methods` YAML entries for standard concerns — `class_methods do ... end` blocks are parsed into
  nested `ClassMethods` modules instead of instance methods, and includers automatically receive
  `extend ::<Concern>::ClassMethods` (including transitive concern dependencies).
- **`extend self` support (`steep.extend_self`, on by default):** Idiomatic `extend self` inside a module previously
  triggered `MixinNonConstantModule` and hid singleton methods. It now resolves automatically to
  `extend ::<EnclosingModule>`.
- **Opt-in `ActionMailer` and `CurrentAttributes` projections (`projections.action_mailer`,
  `projections.current_attributes`):** Generates class-level delivery methods from public inline-typed mailer actions
  and singleton/instance accessors from `CurrentAttributes` `attribute` declarations without handwritten stubs.
- **Declarative custom DSL macros (`projections.macros`, opt-in):** Lets you project RBS signatures from
  codebase-specific macros using `members:` and `per_symbol_arg:` templates (`{{name}}`, `{{class}}`) instead of
  maintaining handwritten reopenings.

### Modular apps, single-source config & gem publishing

Scaling beyond single-directory apps and publishing inline-typed gems previously required duplicating paths across
files and maintaining classic `.rbs` files by hand:

- **Globs and exclusions (`signature_paths`, `checked_paths`, `exclude_paths`):** Supports Packwerk packs, Hanami
  slices, and similar layouts without enumerating every directory manually, and lets you exclude legacy subtrees.
- **One-call `Steepfile` and runtime wiring (`libraries`, `gem_signatures`, `STEEP_KIT.apply_to(self)`):** Define
  stdlib libraries and gem signature paths once in `.steep-kit.yml` and wire both `Steepfile` (checked, excluded, and
  silent donor paths) and `SteepKit::Runtime` from the same config.
- **Distributable classic RBS for gems (`steep-kit emit`, `emit_path`):** Gems authored with inline RBS still need to
  ship classic `.rbs` files for downstream consumers. `steep-kit emit` compiles inline sources, enabled projections,
  and mixin rules into a single `sig/<gem>.rbs` (omitting `private` methods unless `--include-private` is passed), and
  `steep-kit` verifies it stays up to date in CI when `emit_path:` is configured.

### Stricter checks & broader constant inference

- **Catch shadowed inline type names (`checks.lint_shadowed_types`, on by default):** In RBS, writing a bare `String`
  inside `module Core` silently binds to `Core::String` instead of `::String`, causing confusing errors downstream.
  The gate now flags shadowed relative type names and tells you to anchor them as `::String`.
- **Richer constant inference:** Constants built from `Regexp`/`Rational`/`Complex` literals, splatted arrays
  (`[*A, *B]`), merged records (`{ **BASE, key: val }`), or record hash helpers (`[]`, `fetch`, `values_at`, `slice`,
  `except`, `merge`, `keys`, `values`, `invert`) now stay typed instead of falling back to `untyped`.
- **Broader record-key linting (`lint-constant-access`):** Previously only checked `[]` and `fetch` for invalid
  literal symbol keys; now also catches unknown keys passed to `values_at`, `slice`, `except`, `key?`, `has_key?`,
  `include?`, and `member?`.

### ActiveRecord & `rbs_rails` improvements

`rbs_rails` misses several common ActiveRecord patterns and assumes a standard Rails layout:

- **Concern-defined scopes (`rbs_rails.concern_scopes`, on by default):** Scopes declared inside
  `ActiveSupport::Concern` `included do` blocks are recorded during regeneration (automatically via the bundled Rails
  task, or via `SteepKit::RbsRailsScopes` in standalone setups) and emitted on both the model class and its relation
  module.
- **STI relation inheritance (`rbs_rails.sti_relation_methods`, on by default):** Single-table inheritance subclasses
  now include their parent's `GeneratedRelationMethods` so chained parent scopes typecheck on subclasses.
- **Duplicate method deduplication (`rbs_rails.dedupe_methods`, on by default):** Removes duplicate method definitions
  emitted inside the same class or module frame so Steep accepts generated signatures cleanly.
- **Non-Rails ActiveRecord support (`rbs_rails.command`, `rbs_rails.path_helpers`):** Supports custom regeneration
  commands for Hanami/Sinatra apps, optional `path_helpers.rbs` generation, and `load_schema: false` on
  `SteepKit::RbsRailsScratch` when the schema is loaded externally.

### Fixes

- **Accurate `attr_json` projections:** `default: AttrJson::AttributeDefinition::NO_DEFAULT_PROVIDED` now projects as
  nilable, attributes inside `with_options` blocks inherit `array:` and `default:`, and untyped array attributes (such
  as `:json` or custom types) preserve `::Array[untyped]` instead of collapsing to bare `untyped`.
- **Reliable `steep-kit` runs inside Git hooks:** Git pre-commit and pre-push hooks export repository-local `GIT_*`
  environment variables that broke nested git commands during `rbs collection install`. Those variables are now
  isolated during the collection check.
- **Cleaner targeted `steep-kit rbs-rails Model` runs:** Regenerating individual models no longer overwrites
  `path_helpers.rbs`, and stale signatures left behind after a targeted model moves to a new path are removed
  automatically.
- **Nested paths in `steep-kit watch`:** Overlapping parent and child directories (including static roots derived from
  globs) are collapsed before watching so file watchers are not registered redundantly.
- **Complete backtraces in `SteepKit::Runtime`:** Runtime mismatch reports now retain backtrace frames from any
  directory inside the repository root (such as `packs/`, `slices/`, and `adapters/`) rather than only `app/`, `lib/`,
  `spec/`, and `test/`.

## 0.1.2 (2026-12-04)

Compatibility fix for Prism 2 in live editor/LSP sessions.

- **Prevent `NameError` on incomplete constant paths:** Typing a mid-edit constant path such as `Foo::` crashed
  constant inference under Prism 2 because Prism 2 renamed its error-recovery exception. Both Prism 1 and Prism 2
  recovery errors are now rescued.

## 0.1.1 (2026-11-29)

Configuration usability fix for Ruby's YAML parser.

- **Rename `on:` to `for:` in mixin rules:** Ruby's YAML 1.1 parser (`Psych`) parses unquoted `on:` as boolean `true`,
  breaking `mixins.aliases` and `mixins.nested_classes` rules. Replaced `on:` with `for:`, kept quoted `'on':` working
  for backwards compatibility, and added a clear error hint when unquoted `on:` is used.

## 0.1.0 (2026-11-29)

Initial public release — a companion toolkit for adopting inline RBS and Steep in Ruby apps and gems without fighting
runtime metaprogramming, slow incremental checks, or signature drift.

- **Runtime metaprogramming projections (`steep-kit generate` / `watch`):** Generates classic RBS under
  `sig/projected` for `Data.define` / `Struct.new` value classes, class-body `alias` / `alias_method`, and opt-in
  `attr_json` accessors.
- **In-memory inference & mixin contracts (`SteepKit::Steep.setup`):** Infers literal and symbol-keyed record
  constants, resolves value-class and configured dynamic superclasses, and supports opt-in declarative mixin contracts
  (`mixins.class_methods`, `mixins.aliases`, `mixins.nested_classes`).
- **Pre-push & CI gate (`steep-kit`):** Keeps `rbs_collection` synced with its lockfile, lints inline RBS grammar
  pitfalls, validates record-constant key lookups workspace-wide via Rubydex, and enforces `sig/projected` freshness.
- **Steep speed & memory optimizations:** Version-guarded patches for signature-only donor groups, path-indexed
  signature lookups, and completed-typing compaction, plus `steep-kit fast` for targeted body checks.
- **Optional Rails & runtime test tooling:** Scratch-database `steep-kit rbs-rails` regeneration with standalone
  ActiveRecord post-processing (`SteepKit::RbsRailsPostprocess`), and `SteepKit::Runtime` for verifying inline RBS
  against live values during test runs.
