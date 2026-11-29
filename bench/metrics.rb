module SteepKitBenchmark
  class Metrics
    def initialize
      @gc = GC.stat
      @cpu = Process.times
      @started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def to_h
      gc = GC.stat
      cpu = Process.times

      {
        wall_s: Process.clock_gettime(Process::CLOCK_MONOTONIC) - @started,
        cpu_s: cpu.to_a.sum - @cpu.to_a.sum,
        allocations: gc[:total_allocated_objects] - @gc[:total_allocated_objects],
        gc_s: (gc[:time] - @gc[:time]) / 1000.0
      }
    end

    def self.rss_kib
      IO.popen(['/bin/ps', '-o', 'rss=', '-p', Process.pid.to_s], &:read).to_i
    end
  end
end
