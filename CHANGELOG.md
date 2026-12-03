# Changelog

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
