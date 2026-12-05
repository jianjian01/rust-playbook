# Fallibility, Cancellation & Effect Boundaries

Use this guide when designing public error/panic contracts, stateful failure recovery, async cancellation semantics, resource shutdown APIs, or Sans-IO protocol boundaries. For internal error-type cleanup or lock/channel implementation refactors, hand off to the **`rust-refactoring`** skill (when installed, see its failure-semantics and async-lifecycle playbooks); if `rust-refactoring` is not installed, keep changes scoped to the public contract and verify state/cancellation behavior with targeted tests here.

## 1. `Option` vs. `Result` vs. `panic!` as Public Contracts

Design error surfaces from **what the caller can safely do next**, not merely what looks clean in logs:

| Mechanism | Public Contract | Evolution / Misuse Trap |
|---|---|---|
| `Option<T>` | Expected absence with a single obvious reason (`get`, `pop`) | Hides *why* an operation failed when callers need to branch |
| `Result<T, E>` | Recoverable failure or untrusted input; expose stable failure properties (`is_pre_send_transient`, `outcome_unknown`) and preserve `Error::source()` | `.map_err(\|e\| e.to_string())` destroys `source()`; `_ => retry()` on `#[non_exhaustive]` retries future fatal errors |
| `panic!` | Violated documented precondition / programmer bug | Switching previously accepted or `Err`-returning inputs to `panic!` is a **major (`behavior`) break** |

Write `# Errors` and `# Panics` doc sections as **actionable clauses**: state (a) which condition triggers them, (b) whether the receiver remains usable afterward, and (c) whether external side effects are untouched, partially applied, or **unknown**.

## 2. Plausible Wrong Turn: Stateless Retry Classification Erasing Prior Unknown Outcomes

Two fatal public error-design bugs:
1. Merging "connect failed before send" and "sent, response lost" into one `Retryable` error.
2. Providing a stateless `err.should_retry()` that ignores a **prior unknown outcome** or exhausted retry budget—if attempt 1 returned `ResponseLost` and attempt 2 returned `ConnectFailed`, retrying blindly still risks duplicate commits (for internal retry-loop refactoring, hand off to **`rust-refactoring`** if installed; otherwise model retry state explicitly as shown below).

Expose explicit failure properties (`outcome_unknown`, `is_pre_send_transient`), preserve `Error::source()`, and make recovery decisions stateful over `(err, prior_unknown, attempts_left)`:

```rust
use std::error::Error;
use std::fmt;
use std::io;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Recovery { Retry, Reconcile, Abort }

#[derive(Debug)]
enum ErrorKind { ConnectFailed, ResponseLost, InvalidInput }

#[derive(Debug)]
pub struct SubmitError {
    kind: ErrorKind,
    source: Option<io::Error>,
}

impl SubmitError {
    pub fn outcome_unknown(&self) -> bool { matches!(self.kind, ErrorKind::ResponseLost) }
    pub fn is_pre_send_transient(&self) -> bool { matches!(self.kind, ErrorKind::ConnectFailed) }
}

pub fn decide_recovery(err: &SubmitError, prior_unknown: bool, attempts_left: u32) -> Recovery {
    if prior_unknown || err.outcome_unknown() {
        Recovery::Reconcile // Prior unknown outcome is sticky until reconciled
    } else if err.is_pre_send_transient() && attempts_left > 0 {
        Recovery::Retry
    } else {
        Recovery::Abort
    }
}

impl fmt::Display for SubmitError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result { write!(f, "{:?}", self.kind) }
}
impl Error for SubmitError {
    fn source(&self) -> Option<&(dyn Error + 'static)> {
        self.source.as_ref().map(|e| e as &(dyn Error + 'static))
    }
}

let conn_err = SubmitError { kind: ErrorKind::ConnectFailed, source: None };
let lost = SubmitError {
    kind: ErrorKind::ResponseLost,
    source: Some(io::Error::new(io::ErrorKind::TimedOut, "ack timeout")),
};
let bad_req = SubmitError { kind: ErrorKind::InvalidInput, source: None };

assert_eq!(decide_recovery(&conn_err, false, 2), Recovery::Retry);
assert_eq!(decide_recovery(&conn_err, false, 0), Recovery::Abort);
assert_eq!(decide_recovery(&lost, false, 2), Recovery::Reconcile);
assert_eq!(decide_recovery(&conn_err, true, 2), Recovery::Reconcile); // Sticky unknown!
assert_eq!(decide_recovery(&bad_req, false, 2), Recovery::Abort);
assert!(lost.source().is_some());
```

## 3. Async Cancellation, Resource Shutdown & Sans-IO Boundaries

Every public async or stateful I/O API must answer four contract questions explicitly:
1. **Side-effect start point:** Does the operation begin on call (eager) or on first poll (lazy future)?
2. **Cancellation (drop mid-flight):** If the caller drops a future before completion, are partial writes/progress preserved, rolled back, or left in an indeterminate state requiring connection close?
3. **Drop-handle vs. stop-work:** Clearly document whether dropping a handle **detaches** background work (like a task `JoinHandle`) or signals cancellation. Provide an explicit fallible `close()` / `shutdown()` method rather than swallowing I/O flush errors in `Drop`.
4. **When to use Sans-IO:** Separate a pure protocol core from sockets and clocks when you need multiple runtimes/transports or deterministic replay. Document how the driver advances time during idle periods, what happens to buffered bytes on timeout/close, and make closed states **terminal** (no silent resurrection):

```rust
#[derive(Debug, Default)]
pub struct LineCore {
    buf: Vec<u8>,
    deadline_ms: Option<u64>,
    closed: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Action { Deliver(Vec<u8>), CloseTimeout }

impl LineCore {
    pub fn arm_timeout(&mut self, deadline_ms: u64) {
        if !self.closed { self.deadline_ms = Some(deadline_ms); }
    }

    /// Driver must call `poll_timeout(now_ms)` (or `feed(&[], now_ms)`) when idle.
    pub fn feed(&mut self, chunk: &[u8], now_ms: u64) -> Vec<Action> {
        if self.closed { return Vec::new(); }
        if self.deadline_ms.is_some_and(|d| now_ms >= d) {
            self.closed = true;
            self.buf.clear();
            return vec![Action::CloseTimeout];
        }
        let mut actions = Vec::new();
        for &b in chunk {
            if b == b'\n' {
                actions.push(Action::Deliver(core::mem::take(&mut self.buf)));
            } else {
                self.buf.push(b);
            }
        }
        actions
    }
}

// Fragmented input matches whole-packet output under the same deadline schedule.
let (mut whole, mut split) = (LineCore::default(), LineCore::default());
whole.arm_timeout(50);
split.arm_timeout(50);
let a = whole.feed(b"ping\n", 12);
let mut b = split.feed(b"pi", 10);
b.extend(split.feed(b"ng\n", 12));
assert_eq!(a, b);

// Timeout enters a terminal closed state: buffered partial bytes are dropped and cannot resurrect.
assert!(split.feed(b"old", 49).is_empty());
assert_eq!(split.feed(b"", 50), vec![Action::CloseTimeout]);
split.arm_timeout(100);
assert!(split.feed(b"new\n", 51).is_empty());
```

## 4. Verification Gate

- Test every recovery branch (`Retry`, `Reconcile`, `Abort`), sticky `prior_unknown`, retry budget exhaustion, and `Error::source()` preservation.
- Cover every documented `# Panics` contract with a targeted `#[should_panic]` test.
- For stateful/async APIs, test mid-flight future drop, terminal closed-state enforcement, fragmented chunks under active deadlines, and explicit `shutdown()` vs. `Drop`.
