# Profiling, Benchmarking & Structural Optimization Evidence

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`, `std::hint::black_box` stable since 1.66). Load before claiming any performance, memory, or compile-time win, or when planning a structural data/algorithm refactor.
- **Boundary**: For specific allocation/layout/I/O refactoring patterns, see [performance-and-data-layout.md](performance-and-data-layout.md). For Cargo build/dependency hygiene, see [testability-and-build-health.md](testability-and-build-health.md).

---

## 1. Separate the Five Evidence Classes (Never Trust a Proxy)

Before editing code, name **which cost actually matters** and measure that exact metric—do not use allocation count as a proxy for RSS or throughput:

| Target Cost | What to Measure | Common Misleading Proxy |
|---|---|---|
| **Throughput / Tail Latency** | `--release` wall-clock p50 & p99 on representative input | Debug `cargo test` timing or micro-mean on tiny data |
| **Allocation Churn** | Alloc count / bytes allocated per request | Guessing from `.clone()` count in diff |
| **Live Heap / Peak RSS** | Retained heap & process RSS after steady-state + outlier load | Alloc count (a zero-copy slice can pin a 4 MB buffer!) |
| **CPU / Cache Hotspots** | Sampling flamegraph (`[profile.release] debug = "line-tables-only"`) | Optimizing a function that is 1% of total CPU |
| **Compile / Link Time** | `cargo build --timings` (clean, incremental, and test-link separately) | Splitting crates without measuring clean vs. incremental |

---

## 2. Benchmark Hygiene & Do-Nothing Gate

- **Do-Nothing Gate (check first)**: If you cannot reproduce the bottleneck under a representative `--release` workload, **do not land a complexity-adding optimization**. Revert any optimization whose before/after delta is noise.
- **Plausible Wrong Turn**:
  1. Benchmarking in debug mode (`cargo test`)—bounds checks and uninlined iterators invert real release rankings.
  2. Omitting `std::hint::black_box` on inputs/outputs—LLVM constant-folds or dead-code-eliminates the loop to 0 ns.
  3. Omitting setup/conversion cost (e.g., building an index or copying input) from the before/after comparison when the workload is short-lived.

---

## 3. End-to-End Structural Refactor: Hot-Path Hash Lookup → Dense Index

- **Trigger & Root Trace**: A hot scoring/aggregation loop repeatedly hashes external `String` IDs against a `HashMap<String, u64>`.
- **Structural Trade-Off**: Move hashing to **load time** by assigning dense `usize` indices into a `Vec<u64>` while keeping external IDs at the boundary. **Upfront cost**: load-time indexing + extra mapping memory; **constraint**: works cleanly when the key set is static or append-only (deletions require stable slots or re-indexing; see [data-topology-and-mutability.md](data-topology-and-mutability.md)).
- **Differential Proof + `black_box` Timing Harness**: Always prove identical outputs against the legacy implementation across edge cases (duplicates, missing keys, empty input) before comparing `--release` timings:

```rust
use std::collections::HashMap;
use std::hint::black_box;

// Legacy baseline: hashes &str on every event in the hot loop.
pub fn sum_by_hash(weights: &HashMap<String, u64>, events: &[&str]) -> u64 {
    events.iter().filter_map(|k| weights.get(*k)).sum()
}

// Structural refactor: resolve external IDs to dense indices once at load time.
pub struct DenseWeights {
    by_id: Vec<u64>,
    index: HashMap<String, usize>,
}

impl DenseWeights {
    pub fn from_map(weights: &HashMap<String, u64>) -> Self {
        let mut by_id = Vec::with_capacity(weights.len());
        let mut index = HashMap::with_capacity(weights.len());
        for (k, &w) in weights {
            index.insert(k.clone(), by_id.len());
            by_id.push(w);
        }
        Self { by_id, index }
    }

    pub fn compile_events(&self, events: &[&str]) -> Vec<usize> {
        events.iter().filter_map(|k| self.index.get(*k).copied()).collect()
    }

    pub fn sum_dense(&self, compiled: &[usize]) -> u64 {
        compiled.iter().map(|&id| self.by_id[id]).sum()
    }
}

// 1. Differential equivalence check (covers hits, duplicates, and missing keys):
let weights = HashMap::from([("a".into(), 10), ("b".into(), 25)]);
let events = ["a", "missing", "b", "a"];
let dense = DenseWeights::from_map(&weights);
let compiled = dense.compile_events(&events);
assert_eq!(
    black_box(sum_by_hash(black_box(&weights), black_box(&events))),
    black_box(dense.sum_dense(black_box(&compiled))),
);
```

---

## 4. Keep-or-Revert Decision Gate

Keep a performance refactor **only** when all three hold:
1. **Behavioral equivalence**: Differential tests (legacy vs. new) pass on empty, duplicate, missing, and boundary inputs.
2. **Verified target win**: `--release` measurements on representative data show a clear win on the **target** metric (including any setup/conversion cost) without regressing retained memory or p99 latency.
3. **Proportional complexity**: The maintenance cost is justified by the measured gain—otherwise revert your hunks cleanly ([00-refactoring-protocol.md](00-refactoring-protocol.md)).
