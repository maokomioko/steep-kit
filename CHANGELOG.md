# Changelog

## 0.2.0 (2026-12-28)

### Fixed

- `Passes::AttrJson`: treat `default: AttrJson::AttributeDefinition::NO_DEFAULT_PROVIDED` as no default (nilable reader),
  inherit `array:` / `default:` from enclosing `with_options` blocks, and preserve `::Array[untyped]` for untyped array
  attributes (`:json`, custom types).
- `RbsCollection`: isolate `GIT_*` hook environment variables while running `rbs collection install`.
- `Watch`: collapse overlapping parent/child directories and watch static glob roots cleanly.
- `Runtime`: retain backtrace frames from any directory inside the repository root (including `packs/`, `slices/`,
  and `adapters/`) and load configured `libraries:` and `gem_signatures:`.
- `RbsRailsScratch`: skip overwriting `path_helpers.rbs` on targeted `steep-kit rbs-rails Model` runs and clean up
  stale generated signatures when a targeted model has moved paths.
- Unpin `prism` from `~> 1.9` in the development `Gemfile` so CI tests against Prism 2.x.

### Added

- **Implicit parent namespaces (`steep.implicit_namespaces`):** synthesize missing parent `module` declarations in
  memory for compact-path Ruby declarations (e.g. Zeitwerk directories), eliminating handwritten `namespaces.rbs` files.
- **`extend self` & `ActiveSupport::Concern` (`steep.extend_self`, `steep.concern_class_methods`):**
  resolve `extend self` to the enclosing module, route `class_methods do` definitions into nested `ClassMethods`, and
  automatically infer `extend ::<Concern>::ClassMethods` (including transitive concern dependencies) on includers of
  Ruby-declared `ActiveSupport::Concern` modules without YAML config.
- **Config globs, exclusions, shared host config, and `Config#apply_to`:** support glob patterns in `signature_paths` /
  `checked_paths`, `exclude_paths:`, `libraries:`, `gem_signatures:`, `emit_path:`, and single-call `STEEP_KIT.apply_to(self)`
  Steepfile wiring.
- **Shadowed inline type lint (`checks.lint_shadowed_types`):** flag relative inline RBS type names silently captured
  by an enclosing namespace when a top-level constant with the same name exists.
- **Expanded `LiteralInference` and `LintConstantAccess`:** infer `Regexp`/`Rational`/`Complex` literals, splatted array
  constants (`[*A, *B]`), double-splat records (`{ **BASE, key: val }`), and record-constant helpers (`[]`, `fetch`,
  `values_at`, `slice`, `except`, `merge`, `keys`, `values`, `invert`); lint literal symbol keys on `values_at`,
  `slice`, `except`, `key?`, `has_key?`, `include?`, and `member?`.
- **Opt-in projections:** `projections.action_mailer`, `projections.current_attributes`, and declarative
  `projections.macros`.
- **`rbs_rails` upgrades:** concern-defined scope recording (`SteepKit::RbsRailsScopes` + `rbs_rails.concern_scopes`),
  STI `GeneratedRelationMethods` inheritance (`rbs_rails.sti_relation_methods`), duplicate method deduplication
  (`rbs_rails.dedupe_methods`), optional `path_helpers` / `load_schema: false`, and custom `rbs_rails.command` for
  non-Rails ActiveRecord apps.
- **`steep-kit emit`:** emit and `--check` a single distributable classic RBS file (`sig/<gem>.rbs`) from inline RBS
  sources, projections, and mixin rules, with automatic freshness checking in `steep-kit` when `emit_path:` is
  configured.

## 0.1.2 (2026-12-04)

- Prism 2 support: a mid-edit constant path (`Foo::`) no longer raises `NameError` in literal inference, since Prism 2
  renamed `MissingNodesInConstantPathError` to `ErrorRecoveryNodesInConstantPathError`.

## 0.1.1 (2026-11-29)

- Replace the YAML-1.1-unsafe `on:` key in `mixins.aliases` and `mixins.nested_classes` with `for:` (Psych parses
  unquoted `on:` as boolean `true`). Quoted `'on':` remains accepted for backwards compatibility, and unquoted `on:` now
  reports a clear hint pointing to `for:`.

## 0.1.0 (2026-11-29)

Initial public release:

- Inline RBS projection (`steep-kit generate` / `watch`) for `Data.define` / `Struct.new` value classes, class-body
  `alias` / `alias_method`, and opt-in `attr_json` accessors.
- In-memory literal and record-hash constant inference, value-class superclasses, configurable dynamic superclasses, and
  opt-in declarative mixin contracts (`mixins.class_methods`, `mixins.aliases`, `mixins.nested_classes`).
- Pre-push / CI gate (`steep-kit`): frozen `rbs_collection` check, inline grammar lint (including configured required
  method-type checks), Rubydex-backed record-constant key lint, and `sig/projected` freshness check.
- Guarded Steep performance and memory optimizations (`signature_only_donors`, `index_signatures`,
  `compact_completed_typing`) configured via `SteepKit::Steep.setup`.
- `steep-kit fast` wrapper for fast `--validate=skip` body checks with strict path/glob validation.
- Optional `rbs_rails` scratch-database regeneration (`db/schema.rb` and `db/structure.sql`) and standalone ActiveRecord
  `SteepKit::RbsRailsPostprocess`.
- Optional `SteepKit::Runtime` (`require 'steep_kit/runtime'`) for runtime inline-RBS verification in test suites.
