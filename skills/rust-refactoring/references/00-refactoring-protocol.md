# Refactoring Execution Protocol & Diagnostic Router

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Load before any multi-file refactor, or immediately when compiler or semantic errors loop across edits.
- **Role**: Controls *how* you execute a refactor—diagnostic routing, non-destructive rollback, incremental cutover, invariant verification, and stop rules—without trading compile errors for silent behavioral regressions.

---

## 1. The 2-Cycle Circuit Breaker & Diagnostic Router

**Hard Rule — 2-Cycle Circuit Breaker:**
1. Record initial `git status`/diff before editing (and note any pre-existing failures if the baseline is already red).
2. Treat two consecutive **patch → check** cycles that fail to clarify or reduce the same root requirement (even if error codes shift, e.g., `E0507 → E0597 → E0515`)—or speculative edits spreading lifetimes / bounds / `Arc` to unrelated signatures—as a **re-diagnosis signal**: stop editing (multi-file migrations may legitimately take more green slices when each slice is staged and verified).
3. **Revert only your own speculative hunks** back to your checkpoint—never `git restore` whole files over pre-existing user edits. Re-trace from the failing call site using the router below.

| Compiler Diagnostic | Plausible Wrong Turn (Avoid) | Root Question to Trace | First Bounded Local Move | Playbook / L1 Fact |
|---|---|---|---|---|
| `E0502` / `E0499` (conflicting borrows) | Cloning borrowed data or wrapping fields in `RefCell` | Which **disjoint fields** or sub-slices are accessed? | Destructure `let Self { a, b, .. } = self;`, pass `&mut self.field`, or use `split_at_mut` | [data-topology-and-mutability.md](data-topology-and-mutability.md) · L1 [borrowing-and-variance.md](../../rust-reference/references/semantics/borrowing-and-variance.md) |
| `E0382` (use of moved value) / `E0505` (move while borrowed) | Blindly adding `.clone()` at every use site | Should the first consumer borrow `&T` instead of taking `T` by value? | Change non-owning helper params to `&T` / `&[T]`, or reorder uses before the final move | [borrowing-and-clones.md](borrowing-and-clones.md) |
| `E0507` (cannot move out of borrowed content) | Adding `T: Clone` to a generic signature | Should the caller own `T`, or is a `&mut self` field being drained/replaced? | Use `mem::take` / `mem::replace` / `Option::take` on `&mut self`, or borrow `&T` | [borrowing-and-clones.md](borrowing-and-clones.md) |
| `E0597` / `E0716` / `E0515` / `E0521` (lifetime / escaped borrow) | Threading `'a` through structs or using `Box::leak` | Narrow temporary scope, value crossing a scope/task boundary, or stored self-ref into a container? | Bind temporary to `let`; return owned value for scope exit; use handles/indices for stored graph refs | [borrowing-and-clones.md](borrowing-and-clones.md) (values) · [data-topology-and-mutability.md](data-topology-and-mutability.md) (graphs) |
| `E0373` (closure outlives function) | Wrapping everything in `Arc<Mutex<T>>` | Does the closure need shared mutation or just owned inputs? | Capture small owned values with `move` before the closure | [data-topology-and-mutability.md](data-topology-and-mutability.md) · L1 [borrowing-and-variance.md](../../rust-reference/references/semantics/borrowing-and-variance.md) |
| `future cannot be sent between threads safely` | Adding `unsafe impl Send` or blindly swapping to async `Mutex` | Is a `!Send` local (`Rc`, `MutexGuard`) held across `.await`, **or** did the `async fn` capture a `!Send` parameter (even with 0 `.await`s)? | Scope `!Send` locals in `{ ... }` before `.await` (check atomicity!), or convert `!Send` inputs to owned `Send` data before creating the future | [async-concurrency-and-lifecycle.md](async-concurrency-and-lifecycle.md) · L1 [async-and-pin.md](../../rust-reference/references/semantics/async-and-pin.md) |
| `E0277` (non-async `Send`/`Sync` bound, e.g., `thread::spawn`) | Adding `unsafe impl Send/Sync` | Which captured field (`Rc`, `RefCell`, raw ptr) is `!Send`/`!Sync`? | Replace `Rc`/`RefCell` with owned data, `Arc`, or channels across the thread boundary | [data-topology-and-mutability.md](data-topology-and-mutability.md) · [async-concurrency-and-lifecycle.md](async-concurrency-and-lifecycle.md) |

*(Router is non-exhaustive: for other diagnostics, apply the same rule—trace the failing bound from the call site to the single value that violates it before widening signatures.)*

---

## 2. Incremental Migration Protocol (No Big-Bang Rewrites)

When a local cleanup threatens to touch 10+ call sites or multiple crates, use a **single-source-of-truth seam**:

1. **Pin observable behavior**: Add a characterization test locking current edge cases (exact legacy error strings, precedence, ordering) before editing.
2. **Build the new engine behind a crate-private entry point** (`pub(crate)`), keeping the old entry point compiling.
3. **Delegate, never duplicate**: Make the old entry point call the new engine so only one implementation exists during cutover; document its removal condition.
4. **Migrate one representative caller first** (prioritizing `#[cfg(feature = ...)]`, async, or error-matching callers), verify, then migrate remaining callers in small compiling slices and delete the adapter.
5. **External API check**: If the old entry point is externally reachable `pub` in a library crate (or if private field edits alter exported `Send`/`Sync`), **hand off to Layer 3** ([`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md)).

```rust
#[derive(Debug, PartialEq, Eq)]
pub(crate) struct Config { pub(crate) port: u16 }

#[derive(Debug, PartialEq, Eq)]
pub(crate) enum ParseError { MissingPort, InvalidPort(String) }

impl std::fmt::Display for ParseError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::MissingPort => write!(f, "missing port"),
            Self::InvalidPort(raw) => write!(f, "invalid port: {raw}"),
        }
    }
}

// Single source of truth during staged internal cutover:
pub(crate) fn parse_config_typed(input: &str) -> Result<Config, ParseError> {
    let raw = input.strip_prefix("port=").ok_or(ParseError::MissingPort)?;
    let port = raw.parse::<u16>().map_err(|_| ParseError::InvalidPort(raw.to_owned()))?;
    Ok(Config { port })
}

// Temporary crate-internal adapter (delete once all internal callers migrate).
// Characterization tests must pin exact legacy string format and error precedence.
pub(crate) fn parse_config(input: &str) -> Result<Config, String> {
    parse_config_typed(input).map_err(|e| e.to_string())
}

assert_eq!(parse_config("port=8080"), Ok(Config { port: 8080 }));
assert_eq!(parse_config("port=abc"), Err("invalid port: abc".into()));
assert_eq!(parse_config_typed("port=abc"), Err(ParseError::InvalidPort("abc".into())));
```

---

## 3. Compiler-Cannot-Check Invariants Checklist

| Domain Touched | What `rustc` Cannot Catch | Regression to Provoke | Reference |
|---|---|---|---|
| **Temporary scopes / `Drop`** | Lock held longer/shorter, `if let` temporary drop change | Trace drop order or lock re-acquisition around the refactored expression | L1 [evaluation-and-drop.md](../../rust-reference/references/semantics/evaluation-and-drop.md) · [if-let-scope.md](../../rust-reference/references/edition-2024/if-let-scope.md) |
| **Lock scope shrink** | Stale read / TOCTOU race between check and commit | Interleave a concurrent mutation between lock release and re-acquire | [async-concurrency-and-lifecycle.md](async-concurrency-and-lifecycle.md) |
| **Async / `select!` / timeouts** | Dropping a future mid-`.await` loses buffered bytes or partial state | Cancel a live future mid-header/payload and assert intact delivery | [async-concurrency-and-lifecycle.md](async-concurrency-and-lifecycle.md) · L1 [async-and-pin.md](../../rust-reference/references/semantics/async-and-pin.md) |
| **Error cleanup** | Caller retry/backoff/unknown-outcome branch changes | Simulate lost response / retry exhaustion and assert caller decision | [failure-semantics-and-errors.md](failure-semantics-and-errors.md) |
| **I/O & buffering** | `BufReader::into_inner` drops bytes; `BufWriter` drop hides flush error | Test `WriteZero`/short-buffer and explicit `flush()` errors | L1 [io-and-buffering.md](../../rust-reference/references/semantics/io-and-buffering.md) |
| **Iterators & collections** | Lazy iterator side effects skipped; mutated key breaks `Hash`/`Eq` | Assert side-effect count and lookup consistency | L1 [iterators-and-collection-contracts.md](../../rust-reference/references/semantics/iterators-and-collection-contracts.md) |
| **Cargo features** | Workspace feature unification hides broken isolated consumer | Check supported feature subsets + `cargo tree -e features` (Section 4) | [testability-and-build-health.md](testability-and-build-health.md) |

---

## 4. Targeted Cargo Verification Matrix & Tooling Limits

```bash
# 1. Fast inner loop (target package on current host target)
cargo check -p <pkg> --all-targets
cargo test -p <pkg> <test_name>

# 2. Feature-matrix proof (required when the crate defines [features] or #[cfg(feature = ...)])
# Enumerate supported combinations; skip --all-features if the crate has mutually exclusive features.
cargo check -p <pkg> --no-default-features
cargo check -p <pkg> --no-default-features --features <feat>
cargo tree -e features -p <pkg> --no-default-features --features <feat>

# 3. Workspace integration, lints & MSRV (test at declared rust-version when changed)
cargo check --workspace --all-targets
cargo test --workspace
cargo clippy -p <pkg> --all-targets
```

- **Note on isolation**: `-p <pkg>` narrows workspace package selection, but true downstream isolation may still require verifying against a consumer fixture or checking `cargo tree -e features`.
- **`cargo fix` / `cargo clippy --fix` are not semantic verifiers**: They apply `MachineApplicable` edits without proving drop-order, evaluation-order, or lifetime equivalence. Never run `--allow-dirty` / `--broken-code` blindly; inspect `git diff` and re-run tests.

---

## 5. Stop, Rollback & Handoff Rules

Stop and report **Do Not Refactor** (or revert your hunks) when: (1) a perf/build refactor shows no before/after gain, (2) removing a cold-path `.clone()` or concrete type spreads lifetimes/generics/`Arc` to callers, (3) required behavior/target configurations cannot be verified, or (4) externally reachable APIs, auto-traits (`Send`/`Sync`), Cargo feature contracts, or `unsafe` invariants change → **hand off to Layer 3** ([`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md)).
