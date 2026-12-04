# Test Effectiveness & Evidence Boundaries

Use this guide when auditing a test suite, reviewing PR tests, or deciding **where** to place a verification test in Rust. **Line coverage only proves code executed—never that a rule is protected.** Always ask: *if I break this rule on purpose, which test fails?*

## 1. Choose the Right Rust Test Boundary

Different Rust test locations prove different guarantees—do not treat one as a substitute for another:

| Test Location | What It Proves | Blind Spot |
|---|---|---|
| **Unit tests (`src/`, `#[cfg(test)]`)** | Internal invariants, pure logic, edge cases | Can access private items; typically pulls in `dev-dependencies` and `std` harness |
| **Integration tests (`tests/`)** | Public API usage from outside the module tree | Compiled with the package's `dev-dependencies` (can mask missing crate features via feature unification!) |
| **Isolated downstream crate** | Selected SemVer, privacy, `#[non_exhaustive]`, and feature-unification contracts (and packaging *only* if consuming the unpacked `.crate`) | Slower; reserve for B2/B3 public contracts and release gates |
| **Real binary subprocess (`Command`)** | Actual CLI parsing, exit codes, stdout/stderr separation, non-TTY behavior | Does not cover internal library invariants |

**Single-binary integration layout (matklad pattern — trade-off):** By default, each auto-discovered `tests/*.rs` (or `tests/<name>/main.rs`) compiles and links a separate binary; `cargo test` runs separate test binaries **sequentially** while running tests *inside* a binary in parallel. Collapsing integration tests into one `tests/integration/main.rs` (`mod foo; mod bar;`) cuts link overhead **only when link cost is measurable AND tests do not rely on process-isolated global state** (e.g., `OnceLock`, env vars, global loggers).

## 2. Four False-Green Test Patterns

- **Smoke-only assertions** (`assert!(res.is_ok())`): Executes code while ignoring wrong values, dropped fields, or wrong error kinds.
- **Happy-path-only coverage**: Never asserts post-error state, exact boundaries (`0`, `limit`, `max`), or duplicate calls.
- **Brittle call-order mocks**: Asserts private helper call order; breaks on harmless refactors while missing integration bugs.
- **Tautological tests**: Copies the buggy formula into the test, or checks only same-version `decode(encode(x))`.

## 3. Plausible Wrong Turn: Weak Tests That Survive Comparison & Overflow Mutants

Checking only `1` and `100` hits both branches of `try_consume`, yet stays green if `<=` is mutated to `<`. Even testing `u32::MAX` against `limit = 10` still survives mutating `checked_add` to `saturating_add` (because `u32::MAX > 10`)! Kill **both** mutants by pinning exact boundaries (`limit`, `limit + 1`) and testing overflow when `limit == u32::MAX`:

```rust
pub struct Quota {
    limit: u32,
    used: u32,
}

impl Quota {
    pub fn new(limit: u32) -> Self { Self { limit, used: 0 } }

    /// Permits `n` units iff `used + n <= limit`; leaves `used` unchanged on rejection.
    pub fn try_consume(&mut self, n: u32) -> bool {
        let Some(next) = self.used.checked_add(n) else { return false; };
        if next <= self.limit {
            self.used = next;
            true
        } else {
            false
        }
    }

    pub fn used(&self) -> u32 { self.used }
}

// Weak test: survives mutating `<=` to `<` and `checked_add` to `saturating_add`.
let mut weak = Quota::new(10);
assert!(weak.try_consume(1));
assert!(!weak.try_consume(100));

// Effective test: kills `<` vs `<=` AND `saturating_add` overflow mutants, and checks post-error state.
let mut q = Quota::new(10);
assert!(q.try_consume(4));
assert!(q.try_consume(6));          // Exact boundary: 4 + 6 == 10 (kills `<=` -> `<`)
assert_eq!(q.used(), 10);
assert!(!q.try_consume(1));         // Just over boundary
assert_eq!(q.used(), 10);           // Post-failure state intact

let mut max_q = Quota::new(u32::MAX);
assert!(max_q.try_consume(u32::MAX));
assert!(!max_q.try_consume(1));     // Kills `checked_add` -> `saturating_add`!
assert_eq!(max_q.used(), u32::MAX);
```

## 4. Targeted Verification & Regression Gate

- **Manual mutation check**: On a clean copy after baseline passes, temporarily break one critical guard, verify the mutated code compiles and is killed by the target test, then revert.
- **Scoped mutation testing (`cargo mutants -f src/critical.rs`)**: Audit high-risk modules on deterministic, isolated tests. If using nextest, pass **`--test-tool=nextest`** explicitly and remember **nextest does not run doctests** (keep a separate doctest check).
- **Reference oracle / property tests (`proptest`)**: Best for parsers, encoders, canonicalizers, and algorithmic refactors.
- **Bug-fix rule**: Every bug fix needs the smallest regression test that **fails before the fix and passes after** (otherwise record **`Unverified-Hold`**).
