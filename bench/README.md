# Host benchmarks

Run from the SteepKit checkout after `bundle install`. Use a Git host checkout with a
[SteepKit config](../README.md#1-create-a-config-file), a `Steepfile` for Steep and LSP runs, and its RBS
collection already installed if applicable. The benchmarks do not boot the host application or its database.

## Capture the host once

```sh
mkdir -p tmp
snapshot="$(mktemp -d)/host"
bundle exec ruby bench/snapshot.rb /path/to/host "$snapshot"
```

The destination must not exist. `snapshot.rb` copies tracked and unignored Ruby/RBS sources, Steep and collection
configuration, and `.gem_rbs_collection` when present. It records the source revision and corpus digest in
`.steep-kit-benchmark.json`. Keep the same Ruby, bundle and snapshot for both checkouts.

## Measure a checkout

In the same shell, choose the modes you need. Create the output directory first: `run.rb` writes the file
but does not create its parent.

```sh
bundle exec ruby bench/run.rb --root "$snapshot" --mode pipeline --output tmp/pipeline.json
bundle exec ruby bench/run.rb --root "$snapshot" --mode watch --runs 1 --cycles 20 --output tmp/watch.json
bundle exec ruby bench/run.rb --root "$snapshot" --mode graph --runs 1 --cycles 20 --output tmp/graph.json
bundle exec ruby bench/run.rb --root "$snapshot" --mode steep --jobs 2 --runs 2 --output tmp/steep.json
bundle exec ruby bench/lsp.rb --root "$snapshot" --cycles 100 --output tmp/lsp.json
```

`run.rb` starts a fresh process per run. Its modes are:

- `gate`: the normal check, which stops at the first failing stage.
- `pipeline`: time collection, source loading, signature kinds, both lints and projection freshness, even if
  the host disables some checks. A failed lint does not stop later stages, but the run still reports failure.
- `watch`: cold generation, unchanged cycles, and comment edits in a disposable copy. GC and memory probes run
  outside each cycle's timer. Timings exclude listener debounce and editor checking.
- `graph`: repeated Rubydex graph builds followed by GC and memory probes.
- `steep`: `check --no-daemon --validate=skip` with an explicit worker count (and `--group` when configured).
- `steep-full`: full signature validation and body checking without the configured `fast_group` restriction.

To compare another checkout, repeat a command with `--library /path/to/baseline/lib` and a different `--output`
path. Check each run's `exitstatus` and `log` before comparing timings. Steep modes report per-worker allocation
and GC counters; `--profile /tmp/profiles` also records a CPU dump per Steep worker and needs the optional
`stackprof` gem in the bundle.

RSS is sampled every 100 ms over the process tree. Shared fork pages count once per process, so summed RSS is not
unique physical memory. Live Ruby bytes measure objects after GC and are distinct from RSS.

`lsp.rb` launches a separate server with its command socket disabled and edits virtual editor buffers. `--file`
selects a checked source, `--jobs` controls checker count, and `--sample-every` controls full-GC sampling frequency.
JSON results, memory JSONL, and stderr logs share the supplied output prefix. Each edit waits for checking and a hover
request at position 0:0, which may have no hover content. The client shuts down its own server when finished.

Keep generated reports and profiles in `tmp/` or the ignored `bench/results/` directory.
