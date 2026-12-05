---
name: rust-refactoring
description: Fix Rust compile and borrow-checker errors (E0502/E0507/E0597/!Send), plan bounded behavior-preserving refactors, fix async cancellation or state bugs, and choose internal implementation trade-offs without unnecessary clones or Arc<Mutex> shortcuts. Use when editing Rust code to fix compiler errors, concurrency bugs, or internal structure. Do not use for trivial typo edits, read-only code reviews (use rust-engineering-quality), or public API SemVer contracts (use rust-design-guidelines).
---

# Rust Refactoring (Layer 2: Execution Playbooks & Trade-Offs)

Control the refactoring trajectory so edits stay bounded, preserve caller-visible behavior, and avoid both defensive hacks (`.clone()`/`Arc<Mutex>` everywhere) and dogmatic over-engineering.

## 1. Probe Context & Run the Do-Nothing Gate First

Before editing code, establish constraints and verify the refactor is worth doing:

1. **Workspace & dirty-tree baseline**: Inspect `Cargo.toml` (workspace + target crate) for `edition`, `rust-version`, `[lints]`, `[features]`, crate type (`lib` vs. `bin`), and existing dependencies; check `clippy.toml` / `.cargo/config.toml` and `git status` so pre-existing user edits are never reverted.
2. **Blast radius**: Classify the target as crate-private vs. externally reachable `pub` API, hot path vs. cold path, single-crate vs. workspace, `std` vs. `no_std`.
3. **Do-Nothing Gate (decide before editing)**: Record (a) the observable defect or driver, (b) the cheapest viable option including doing nothing, and (c) the test/metric that proves success. If a simpler pattern—such as a cold-path `.clone()` that cleanly separates two owners, or a concrete type instead of a generic—already works with negligible cost, **stop and recommend not refactoring**.

## 2. Route by Failure Mode or Refactoring Intent

Load **`references/00-refactoring-protocol.md`** when planning a multi-file migration or breaking out of compiler-error loops. Start with **1** playbook matching the primary failure mode (load at most 1 secondary playbook if root-cause tracing crosses domains):

| Failure Mode / Refactoring Intent | Reference File |
|---|---|
| Compiler errors moving across edits (`E0502`/`E0382`/`E0505`/`E0507`/`E0521`/`E0597`/`!Send`), local cleanup turning into workspace rewrite, incremental seam/adapter cutover, verification commands | `references/00-refactoring-protocol.md` |
| `.clone()` vs. lifetime or retained-buffer contagion, `&str` vs. `Cow` vs. `Arc<str>`, `E0507` moving out of `&mut self` (`mem::take`/`replace`), `HashMap::entry` borrowed-key allocation trap | `references/borrowing-and-clones.md` |
| God structs, `E0502`/`E0499` struct borrow splitting, downgrading `Rc<RefCell>`/`Arc<Mutex>` webs (`Cell`/`OnceLock`), self-referential & object-graph handles/indices | `references/data-topology-and-mutability.md` |
| Premature or leaky abstractions, single-impl mock traits, generic/associated-type archaeology, concrete vs. closed `enum` vs. `dyn Trait` vs. generics, monomorphization bloat, boolean blindness / newtype / typestate ladder | `references/abstraction-detox-and-types.md` |
| Error cleanup breaking caller retry/timeout/partial-commit decisions, `unwrap()`/`expect()` triage, `enum` vs. opaque vs. boxed errors, losing `source()` context, `?`/`let-else` vs. combinator readability | `references/failure-semantics-and-errors.md` |
| Lock scope shrink introducing TOCTOU/atomicity bugs, holding guards across `.await`, `select!`/cancellation dropping partial progress, blocking in async, channel backpressure & task shutdown ownership | `references/async-concurrency-and-lifecycle.md` |
| Protocol/session state bugs, invalid state combinations, partial transitions leaving poisoned state, reentrancy, idempotency & in-memory interruption/panic or pending-effect recovery | `references/state-machines-and-recovery.md` |
| Optimization improving a proxy metric (alloc count) while hurting retained memory or tail latency, intermediate `.collect()`, buffer reuse, large enum variants, AoS/SoA layout, I/O batching | `references/performance-and-data-layout.md` |
| Measuring throughput vs. allocs vs. live heap/RSS vs. build time, `black_box`/release benchmark hygiene, structural hash-to-dense-index refactor with differential proof | `references/profiling-and-benchmarks.md` |
| Untestable code tempting mock-trait explosion (clock/RNG/I/O seams, characterization tests); workspace build green while an isolated package/feature consumer fails (`cargo tree -e features`), compile-time/monomorphization hygiene | `references/testability-and-build-health.md` |
| Modernizing legacy Rust boilerplate safely (`get_disjoint_mut`, `array_windows`, `let` chains / `if let` guards, `AsyncFnMut`, trait upcasting, `DropGuard`, `assert_matches!`, `cfg_select!`, `NumBuffer`, `algebraic_*`) within project MSRV/Edition | `references/modernizing-idioms.md` |

## 3. Execution Loop

1. **State surviving invariants first**: Write down what callers depend on that `rustc` cannot prove—drop order, lock atomicity, cancellation partial progress, retry/idempotency classification, ordering, and feature-flag behavior.
2. **Pin the baseline**: Run the narrowest relevant check/test first (and supported feature builds if the crate defines Cargo features). Add a characterization test if the behavior under change has no coverage.
3. **Make one bounded patch**: Put new internals behind an existing entry point or crate-private seam; migrate one representative caller before widening. Preserve behavior unless the user explicitly asked for a behavioral fix.
4. **Re-diagnosis Circuit Breaker**: If two consecutive **patch → check** cycles fail to clarify or reduce the same root requirement (even if error codes shift, e.g., `E0507 → E0597 → E0515`)—or force threading lifetimes, bounds, or `Arc`/`Mutex` across unrelated files—**stop, revert only your own speculative hunks**, and re-trace from the failing call site using `references/00-refactoring-protocol.md` (multi-file migrations may take more green slices when each slice is staged and verified).
5. **Provoke the likely regression**: Do not stop at "it compiles." Run or add a targeted test for the failure mode the patch could introduce (e.g., mid-stream cancellation, concurrent interleaving, simulated lost response, isolated `--no-default-features` check).
6. **Close the loop & audit diff**: Remove temporary adapters once cutover finishes. Inspect `git diff` to verify no Forbidden Shortcuts slipped in. For performance or compile-time refactors, require before/after measurements; revert if the claimed win does not materialize.

## 4. Forbidden Shortcuts & Layer Handoffs

**Never** introduce these shortcuts to get a green build:
- Adding broad `#[allow(...)]` attributes to silence refactor fallout (when a narrow local override is genuinely justified on Rust >= 1.81, prefer `#[expect(..., reason = "...")]` so stale suppressions warn automatically).
- Weakening, ignoring, or deleting existing tests or assertions.
- Introducing `unsafe`, `Box::leak`, `todo!()`, or new third-party dependencies/runtimes merely to bypass a borrow or type error.
- Claiming "tests pass" or "faster" without actually running the relevant verification or benchmark.
- Silently widening a private cleanup into an externally reachable public API or workspace-wide rewrite.

**Hand off cleanly across layers (no speculative pre-loading; standalone-safe—if a companion skill is not installed, complete what can be verified here and state any unverified gaps explicitly):**
- **Need an exact language/version guarantee not already covered in the loaded playbook** (`Drop` order, `Send`/`Pin` rules, variance, MSRV/Edition 2024 behavior)? Consult **`rust-reference`** (Layer 1); if unavailable, verify against the local toolchain (`rustc --version` / `cargo check`) or mark as unverified.
- **Changing an externally reachable B2/B3 contract** (published `pub` signature, trait bound, exported auto-trait via private fields, Cargo feature contract, or `unsafe` invariant—**not** B0/B1 internal crates)? Stop and invoke **`rust-design-guidelines`** (Layer 3) before committing; if unavailable, verify compatibility with a minimal downstream caller under the target feature matrix and avoid speculative public changes.
