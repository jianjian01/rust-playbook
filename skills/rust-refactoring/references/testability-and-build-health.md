# Testability Seams & Build/Feature Health Refactoring

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Load when making code deterministic/testable without mock-trait explosion, fixing workspace-green / isolated-consumer feature failures, or diagnosing slow compile times and dependency bloat.
- **Boundary**: For Cargo feature additivity contracts and public module/crate boundaries, hand off to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md). For Rust 2024 Cargo resolver and `default-features = false` MSRV rules, see L1 [cargo.md](../../rust-reference/references/edition-2024/cargo.md).

---

## 1. Effect Seams Without Mock-Trait Explosion

- **Trigger & Root Trace**: Business logic directly calls `SystemTime::now()`, randomness, env vars, or `std::fs`, making tests flaky or tempting single-impl mock traits (`trait Clock`, `trait Fs`).
- **Do-Nothing Gate**: When a real lightweight component (e.g., `std::io::Cursor` in memory, or a temp directory for a real file test) runs deterministically in milliseconds, test against it directly instead of inventing fakes.
- **Plausible Wrong Turn**: Threading `<C: Clock, F: Fs>` generics through production structs solely for unit tests, or widening private items to `pub` / `#[cfg(test)] pub` just to poke internals.
- **First Bounded Patch**: Push nondeterminism and I/O to a thin outer shell; pass **plain values** (`now_secs: u64`) or standard traits (`impl Read`) into pure decision functions:

```rust
use std::io::{BufRead, Cursor};

// Pure decision: deterministic, zero mock traits, zero generics.
pub fn is_expired(issued_at_secs: u64, ttl_secs: u64, now_secs: u64) -> bool {
    now_secs.saturating_sub(issued_at_secs) >= ttl_secs
}

// Standard-trait I/O seam: works with `BufReader<File>` in prod and `Cursor` in tests.
pub fn count_non_empty_lines(reader: impl BufRead) -> std::io::Result<usize> {
    let mut count = 0;
    for line in reader.lines() {
        if !line?.trim().is_empty() { count += 1; }
    }
    Ok(count)
}

assert!(!is_expired(100, 60, 159));
assert!(is_expired(100, 60, 160));
assert_eq!(count_non_empty_lines(Cursor::new(b"a\n\n  \nb\n")).unwrap(), 2);
```

- **Failure to Provoke**: Test boundary ticks (`issued_at + ttl - 1`, `issued_at + ttl`, clock skew `now < issued_at`) and I/O edge cases (empty input, missing trailing newline).

---

## 2. Characterization Tests & Verification Method Selection

- **Trigger & Root Trace**: Refactoring legacy or under-tested code where reorganizing ownership, errors, concurrency, or layout risks silent behavior drift.
- **First Bounded Patch**: Before editing production code, add a narrow characterization test at the **existing entry point** pinning observable edge cases (exact error variants/messages, precedence, ordering). Never weaken or delete it during the refactor (see [00-refactoring-protocol.md](00-refactoring-protocol.md)).

Choose the **cheapest verification method** that actually proves the invariant at risk:

| Method | Use When | What It Proves (and Its Blind Spot) |
|---|---|---|
| **Differential test** (old vs. new) | Structural/algorithmic refactors (e.g., [profiling-and-benchmarks.md](profiling-and-benchmarks.md)) | Proves identical output on shared inputs; does *not* catch bugs already in the old code |
| **Fault / cancellation injection** | Async `select!`, retry/timeout cleanup, lock-scope shrink, I/O | Proves partial-progress, unknown-outcome, and interleaving behavior under failure |
| **Property / state-machine tests** | Parsers, codecs, `(state × event)` transition matrices | Explores edge-case combinations beyond hand-picked examples; only as strong as the invariant |
| **Miri (`cargo +nightly miri test`)** | Refactors touching `unsafe`, raw pointers, or `MaybeUninit` | Detects UB on executed paths; cannot inspect opaque FFI bodies or all thread schedules |
| **Concurrency model checking** (e.g., Loom) | Small atomic/lock-free or custom sync primitives | Exhaustively checks interleavings; keep target scope tiny (state-space explosion on full apps) |

---

## 3. Workspace-Green vs. Isolated Consumer Feature Failures

- **Trigger & Root Trace**: `cargo test --workspace` passes, yet a downstream consumer building your crate with `--no-default-features` or a single feature fails to compile. A sibling workspace member silently enabled the missing dependency feature via Cargo feature unification.
- **Plausible Wrong Turn**: Assuming `cargo check --workspace` or `cargo check --all-features` proves feature combinations work independently.
- **First Bounded Patch**: Reproduce the failing package and feature subset in isolation (use `--lib` or a downstream consumer fixture, since `--all-targets` includes `dev-dependencies` that can silently enable the missing feature!). Fix `Cargo.toml` with the right syntax:
  - Use **`dep/feat`** (or `dep:dep` + `dep/feat`) when your feature *requires* activating optional `dep`.
  - Use **`dep?/feat`** (weak dependency feature) *only* when you want to forward `feat` if `dep` is already enabled by another feature.

```bash
# Reproduce isolated library feature subsets without dev-dependency masking
cargo check -p <pkg> --lib --no-default-features
cargo check -p <pkg> --lib --no-default-features --features <feat>

# Inspect which crate activated each dependency feature
cargo tree -e features -p <pkg> --no-default-features --features <feat>
```

- **Failure to Provoke**: Re-run the exact failing isolated feature command (and declared MSRV if changed) after patching; if a `Cargo.toml` feature contract changes for downstream users, hand off to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md).

---

## 4. Compile-Time & Dependency-Graph Hygiene

- **Trigger & Root Trace**: Slow incremental rebuilds, large binaries, or duplicate dependency versions inflating build graphs.
- **Do-Nothing Gate**: **Do not blindly split one crate into many micro-crates**—over-splitting adds orphan-rule friction, boilerplate, and link overhead, and often worsens clean-build time.
- **First Bounded Patch**: Measure clean, incremental, and test-link timings **before and after** (`cargo build --timings`, `cargo tree -d` for duplicate major versions), then apply the highest-ROI local fixes first:
  1. Disable unused default features on heavy dependencies (`default-features = false`).
  2. Replace bloated generic functions with 1-line shims calling non-generic inner functions ([abstraction-detox-and-types.md](abstraction-detox-and-types.md)).
  3. Extract a **stable leaf crate** (e.g., core types/protocol with minimal dependencies) only when heavy downstream crates repeatedly rebuild unchanged core logic.
- **Failure to Provoke**: Record before/after build timings; revert structural crate splits that add complexity without a measurable speedup.
