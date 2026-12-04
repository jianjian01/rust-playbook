# Failure Semantics & Error-Handling Refactoring

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Load when cleaning up error types, triaging `unwrap()`/`expect()`, fixing lost error context/chains, or flattening error control flow.
- **Boundary**: For `pub` error SemVer (`#[non_exhaustive]`, `# Errors`/`# Panics` doc contracts, `Result` vs. `panic!` API policy), hand off to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md). For staged error-type migration across many callers without big-bang rewrites, see [00-refactoring-protocol.md](00-refactoring-protocol.md).

---

## 1. Preserve Caller Retry & Unknown-Outcome Semantics First

- **Trigger & Root Trace**: Refactoring error types across a client, storage, or RPC boundary. Before choosing `enum` vs. `Box<dyn Error>`, follow the error into the caller that decides whether to **retry (with backoff & budget), reconcile, or abort**.
- **Do-Nothing Gate**: If the error terminates a top-level CLI/script with an exit code and no programmatic retry or recovery branch, do not invent a multi-layer error hierarchy.
- **Plausible Wrong Turn**: Collapsing "timed out waiting for reply after request was transmitted" into a generic `Retryable` variant. A lost response after a remote commit means the **outcome is unknown**—blindly retrying a non-idempotent write duplicates side effects. Likewise, a `ConnectionRefused` on a *later* attempt never erases an earlier unknown outcome.

```rust
#[derive(Debug, PartialEq, Eq)]
pub enum ChargeError {
    Rejected,          // Permanent: do not retry
    ConnectionRefused, // Failed before request left client (no prior unknown attempt): retryable
    ResponseTimedOut,  // Request may have committed: reconcile, do not blindly re-charge
}

#[derive(Debug, PartialEq, Eq)]
pub enum RetryDecision { Abort, RetryWithBackoff, ReconcileStatus }

pub fn decide(err: &ChargeError, prior_unknown: bool, attempts_left: u8) -> RetryDecision {
    if prior_unknown || matches!(err, ChargeError::ResponseTimedOut) {
        return RetryDecision::ReconcileStatus;
    }
    match err {
        ChargeError::Rejected => RetryDecision::Abort,
        ChargeError::ConnectionRefused if attempts_left > 0 => RetryDecision::RetryWithBackoff,
        ChargeError::ConnectionRefused => RetryDecision::Abort,
        ChargeError::ResponseTimedOut => unreachable!(),
    }
}

assert_eq!(decide(&ChargeError::ResponseTimedOut, false, 3), RetryDecision::ReconcileStatus);
assert_eq!(decide(&ChargeError::ConnectionRefused, true, 3), RetryDecision::ReconcileStatus);
assert_eq!(decide(&ChargeError::ConnectionRefused, false, 0), RetryDecision::Abort);
```

- **Failure to Provoke**: Test retry-budget exhaustion, `ConnectionRefused` *after* a prior `ResponseTimedOut`, and simulated lost responses after a remote commit.

---

## 2. Error Representation, Granularity & Preserving `source()`

- **Trigger & Root Trace**: Flat `Result<T, String>`, `.map_err(|e| e.to_string())` erasing structured causes, or a single 40-variant crate-wide `Error` enum forcing callers to match impossible variants.
- **Do-Nothing Gate**: At an application binary's top-level presentation boundary, a boxed dynamic error (or `anyhow`, if already a dependency) is often cleaner than custom enums.
- **Plausible Wrong Turn**:
  1. `.map_err(|e| format!("read config: {e}"))`—destroys `Error::source()`, preventing callers/loggers from inspecting `io::ErrorKind` or structured causes.
  2. One giant crate-wide `Error` enum—leaks internal dependency types and forces unrelated callers to handle impossible variants.

| Representation | Best When | Cost / Hazard |
|---|---|---|
| Narrow per-operation `enum` | Callers branch on specific failure causes | Verbose if copied blindly across every internal helper |
| Opaque wrapper struct (`source()` + query methods) | Library boundary needing context + `is_retryable()` without exposing internals | Slightly more boilerplate (or `thiserror` if already in `Cargo.toml`) |
| `Box<dyn Error + Send + Sync>` | Application top-level / CLI / plugin boundary | Defaults to `+ 'static`; callers cannot exhaustively match |

```rust
use std::error::Error;
use std::fmt;
use std::io;

#[derive(Debug)]
pub struct LoadError {
    path: String,
    source: io::Error,
}

impl fmt::Display for LoadError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "failed to load config at '{}'", self.path)
    }
}

impl Error for LoadError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        Some(&self.source)
    }
}

let err = LoadError {
    path: "app.toml".into(),
    source: io::Error::new(io::ErrorKind::NotFound, "missing"),
};
assert!(err.to_string().contains("app.toml"));
let io_err = err.source().and_then(|s| s.downcast_ref::<io::Error>()).unwrap();
assert_eq!(io_err.kind(), io::ErrorKind::NotFound);
```

- **Trait-Object Bounds & Failure to Provoke**: `Box<dyn Error + Send + Sync>` implies `+ 'static`, so converting an owned wrapper requires its fields to be `Send + Sync + 'static`. `Error::source()` returns only `&(dyn Error + 'static)` (not `Send + Sync`), and `downcast_ref::<T>()` requires concrete `'static` `T`—do not make downcasting a library's stable classification API (expose methods like `is_retryable()` instead). Assert context (without leaking secrets/PII) and `err.source().is_some()`.

---

## 3. `unwrap()` / `expect()` Triage

- **Trigger & Root Trace**: `.unwrap()` / `.expect()` in production or library paths.
- **Do-Nothing Gate**: Keep `.expect("invariant: ...")` inside tests or for **locally proven invariants** where returning `Result` would invent an unreachable error branch for callers.
- **Plausible Wrong Turn**: Either (a) leaving `.unwrap()` on untrusted input, I/O, UTF-8 slicing, or network parsing, or (b) mechanically converting an impossible-to-fail internal invariant into `Result`, polluting every caller.
- **First Bounded Patch**: Convert external/I/O/parsing failures to `Result`/`Option`; for true local invariants, either encode the invariant in types (see [state-machines-and-recovery.md](state-machines-and-recovery.md)) or use `.expect("concrete reason invariant holds")`.

---

## 4. Control-Flow Flattening: `?` & `let-else` vs. Combinators

- **Trigger & Root Trace**: Deeply nested `match`/`if let` pyramids—or 6+ chained `.and_then().map_or_else().transpose()` combinators hiding early exits and side effects.
- **Do-Nothing Gate**: Leave simple 1–2 step `.map()`, `.unwrap_or()`, or `.ok_or(...)?` expressions alone—they are already idiomatic.
- **Plausible Wrong Turn**: Cramming `?`, `break`/`continue`, or mutable side effects into nested combinator closures—or sneaking in `.trim()` while flattening a parser, which silently widens accepted inputs!

```rust
pub fn parse_port(line: &str) -> Result<u16, &'static str> {
    let Some(raw) = line.strip_prefix("port=") else {
        return Err("missing port prefix");
    };
    // Do not add `.trim()` unless whitespace acceptance is an explicit spec change.
    raw.parse::<u16>().map_err(|_| "invalid port number")
}

assert_eq!(parse_port("port=8080"), Ok(8080));
assert_eq!(parse_port("port= 8080"), Err("invalid port number"));
assert_eq!(parse_port("port=70000"), Err("invalid port number"));
```

- **Failure to Provoke**: Verify exact error precedence, whitespace rejection/acceptance, and integer overflow inputs survive flattening (see L1 [evaluation-and-drop.md](../../rust-reference/references/semantics/evaluation-and-drop.md)).
