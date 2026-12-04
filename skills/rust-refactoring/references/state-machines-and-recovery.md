# State Machines & Partial-Transition Recovery

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Load when refactoring `Option`/bool state soup, fixing partial transitions that leave poisoned state, or hardening protocol/session transitions against invalid events, reentrancy, and retries.
- **Boundary**: For `mem::take`/`mem::replace` ownership mechanics, see [borrowing-and-clones.md](borrowing-and-clones.md). For async cancellation across `.await`, see [async-concurrency-and-lifecycle.md](async-concurrency-and-lifecycle.md). For externally reachable `pub` enum SemVer (`#[non_exhaustive]`), hand off to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md).

---

## 1. Collapsing `Option`/Bool Soup into an Explicit Phase `enum`

- **Trigger & Root Trace**: A struct carries coupled flags and `Option`s (`connected: bool`, `session_id: Option<u64>`, `closed_reason: Option<String>`), forcing `.unwrap()` calls that assume cross-field invariants hold.
- **Do-Nothing Gate**: Keep `Option<T>` on external DTOs / partial config patches where any subset of fields is legitimately optional at parse time; validate into a typed phase `enum` once at the boundary.
- **Plausible Wrong Turn**: Jumping to compile-time Typestate (`Session<Connecting>`, `Session<Active>`) when sessions live in a `HashMap<Id, Session>` or transition on runtime network events. A **runtime phase `enum`** keeps storage homogeneous while making illegal field combinations unrepresentable.

```rust
#[derive(Debug, PartialEq, Eq)]
pub enum Session {
    Disconnected,
    Active { session_id: u64 },
    Closed { reason: String },
}

impl Session {
    pub fn session_id(&self) -> Option<u64> {
        match self {
            Self::Active { session_id } => Some(*session_id),
            Self::Disconnected | Self::Closed { .. } => None,
        }
    }
}

assert_eq!(Session::Active { session_id: 99 }.session_id(), Some(99));
```

- **Failure to Provoke**: Verify every former `.unwrap()` site disappears and test invalid transitions out of `Closed` and `Disconnected`.

---

## 2. Atomic & Panic-Safe Transitions (No Poisoned Half-State)

- **Trigger & Root Trace**: A `&mut self` transition mutates part of `self` (or `mem::replace`s `self.state` with a dummy placeholder) before a fallible check `?` or panic, leaving `self` corrupted for subsequent calls.
- **Do-Nothing Gate**: Consuming `self` by value prevents caller-visible in-place half-state *only* when the consumed value is not mutated and returned inside `Err((self, err))` and no external side effects occurred—panics or dropped futures can still discard the only owned state or poison an enclosing `Mutex`.
- **Plausible Wrong Turn**: Calling `mem::replace(&mut self.state, State::Dummy)` before fallible validation/I/O and returning early on `Err`—leaves `Dummy` permanently stuck in `self`. Also remember `*self = new_state` runs the **old value's `Drop`** (which can panic if custom `Drop` is fallible).
- **First Bounded Patch**: **Validate and compute fallible outputs first, then commit the state change** (in-memory only—durable transitions require a transactional DB/WAL commit):

```rust
#[derive(Debug, PartialEq, Eq)]
pub enum JobState {
    Queued { attempts: u8 },
    Running { worker: String },
    Done,
}

#[derive(Debug, PartialEq, Eq)]
pub enum StartError { EmptyWorker, InvalidState }

impl JobState {
    pub fn start(&mut self, worker: &str) -> Result<(), StartError> {
        if worker.is_empty() { return Err(StartError::EmptyWorker); }
        if !matches!(self, Self::Queued { .. }) { return Err(StartError::InvalidState); }
        *self = Self::Running { worker: worker.to_owned() }; // Pure commit after validation
        Ok(())
    }
}

let mut job = JobState::Queued { attempts: 1 };
assert_eq!(job.start(""), Err(StartError::EmptyWorker));
assert_eq!(job, JobState::Queued { attempts: 1 }); // Prior state survived failed transition
assert_eq!(job.start("w-1"), Ok(()));
assert_eq!(job, JobState::Running { worker: "w-1".into() });
```

- **Failure to Provoke**: Trigger every `Err` branch (and panic during preparation or custom `Drop` if applicable) and assert the surviving state and side-effect count. Do not conflate domain-state validity with outer `Mutex` poisoning.

---

## 3. Exhaustive Transitions, Pending Effects & Reentrancy

- **Trigger & Root Trace**: Catch-all `_ => Ok(())` arms swallowing out-of-order events, invoking callbacks before state commits, or marking a state `Closed` *before* a required close notification is delivered/acknowledged.
- **Do-Nothing Gate**: When duplicate delivery is expected, handle it in an **explicit idempotent match arm**—never hide it behind `_ => {}`.
- **Plausible Wrong Turn**: Committing `ConnState::Closed` immediately on `Event::Close` and returning `NoOp` on duplicate `Close`. If execution interrupts before `EmitClose` is sent/acknowledged, retrying `Close` silently drops the required notification forever!
- **First Bounded Patch**: Match `(state, event)` exhaustively and track required outbound effects in an explicit **`Closing` (pending-effect) state** (or transactional outbox for durable protocols) until acknowledged:

```rust
#[derive(Debug, PartialEq, Eq)]
pub enum ConnState { Open, Closing, Closed }

#[derive(Debug, PartialEq, Eq)]
pub enum Event { Data, Close, CloseAck }

#[derive(Debug, PartialEq, Eq)]
pub enum Action { ProcessData, EmitClose, NoOp }

pub fn step(state: &mut ConnState, ev: Event) -> Result<Action, &'static str> {
    match (&*state, ev) {
        (ConnState::Open, Event::Data) => Ok(Action::ProcessData),
        (ConnState::Open, Event::Close) => {
            *state = ConnState::Closing;
            Ok(Action::EmitClose) // Execute side effect AFTER state commit
        }
        (ConnState::Closing, Event::Close) => Ok(Action::EmitClose), // Retry unacked effect
        (ConnState::Closing, Event::CloseAck) => {
            *state = ConnState::Closed;
            Ok(Action::NoOp)
        }
        (ConnState::Closed, Event::Close | Event::CloseAck) => Ok(Action::NoOp),
        (ConnState::Open, Event::CloseAck) => Err("unexpected close ack"),
        (ConnState::Closing | ConnState::Closed, Event::Data) => Err("data after close"),
    }
}

let mut s = ConnState::Open;
assert_eq!(step(&mut s, Event::Close), Ok(Action::EmitClose));
assert_eq!(step(&mut s, Event::Close), Ok(Action::EmitClose)); // Interrupted send retried safely
assert_eq!(step(&mut s, Event::CloseAck), Ok(Action::NoOp));
assert_eq!(step(&mut s, Event::Close), Ok(Action::NoOp));     // Confirmed close is idempotent
assert_eq!(step(&mut s, Event::Data), Err("data after close"));
```

- **Failure to Provoke**: Cover the full `(state × event)` matrix, including interruption before effect send, interruption after send but before ack, duplicate acks, and illegal post-close events. Note that re-emitting `EmitClose` on retry is safe only when the receiver handles duplicate close notifications idempotently (or deduplicates via an operation ID).
