# Host benchmarks

Run each comparison with the same Ruby, gems, and source snapshot. The scripts record loaded versions and source
revisions. They do not boot the host application or its database.

```sh
bundle exec ruby bench/snapshot.rb /path/to/host /tmp/steep-kit-host
bundle exec ruby bench/run.rb --root /tmp/steep-kit-host --mode pipeline --output tmp/pipeline.json
bundle exec ruby bench/run.rb --root /tmp/steep-kit-host --mode watch --runs 1 --cycles 20 --output tmp/watch.json
bundle exec ruby bench/run.rb --root /tmp/steep-kit-host --mode graph --runs 1 --cycles 20 --output tmp/graph.json
bundle exec ruby bench/run.rb --root /tmp/steep-kit-host --mode steep --jobs 2 --runs 2 --output tmp/steep.json
bundle exec ruby bench/lsp.rb --root /tmp/steep-kit-host --cycles 100 --output tmp/lsp.json
```

`snapshot.rb` copies tracked and unignored Ruby/RBS sources, Steep and collection configuration, and the installed RBS
collection into a new destination. Use that snapshot for every version being compared.

`run.rb` starts a fresh process per run. Its modes are:

- `gate`: the normal check, which stops at the first failing stage.
- `pipeline`: individual check stages, including stages after a failed lint. The run still reports failure.
- `watch`: cold generation, unchanged cycles, and comment edits in a disposable copy. GC and memory probes run
  outside each cycle's timer. Timings exclude listener debounce and editor checking.
- `graph`: repeated Rubydex graph builds followed by GC and memory probes.
- `steep`: `check --no-daemon --validate=skip` with an explicit worker count (and `--group` when configured).
- `steep-full`: the same check with full signature validation.

`--library /path/to/baseline/lib` selects another checkout. `--profile /tmp/profiles` records a StackProf CPU dump per
Steep worker and needs the optional `stackprof` gem. The report includes per-worker allocation and GC counters.

RSS is sampled every 100 ms over the process tree. Shared fork pages count once per process, so summed RSS is not
unique physical memory. Live Ruby bytes measure objects after GC and are distinct from RSS.

`lsp.rb` launches a separate server with its command socket disabled and edits virtual editor buffers. `--file`
selects a checked source, `--jobs` controls checker count, and `--sample-every` controls full-GC sampling frequency.
JSON results, memory JSONL, and stderr logs share the supplied output prefix. Each edit waits for checking and a hover
request at position 0:0, which may have no hover content. The client shuts down its own server when finished.

Keep generated reports and profiles in `tmp/` or the ignored `bench/results/` directory.
