# Async, Concurrency & Task-Lifecycle Refactoring

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`), runtime-agnostic (`std` + general async principles). Load when fixing `!Send` lock-across-`.await` errors, lock contention, `select!`/timeout cancellation bugs, blocking in async contexts, or channel/shutdown refactors.
- **Boundary**: For exact `async` `Send` capture, `Pin`, `Drop`, and atomic ordering rules, see L1 [async-and-pin.md](../../rust-reference/references/semantics/async-and-pin.md) and [atomics-and-memory-model.md](../../rust-reference/references/semantics/atomics-and-memory-model.md). If changing exported `Send`/`Sync` bounds, hand off to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md).

---

## 1. Lock Scope Shrink vs. TOCTOU Atomicity

- **Trigger & Root Trace**: `future cannot be sent between threads safely` from holding `std::sync::MutexGuard` across `.await`, or contention from slow I/O under a lock. Trace what has already been observed or committed before releasing the lock and what a concurrent caller can interleave.
- **Do-Nothing Gate**: If the critical section is fast, pure in-memory work with **no `.await`** and low contention, keep `std::sync::Mutex`—do not swap to an async mutex (note: heavy contention on a short lock can still block executor threads).
- **Plausible Wrong Turn**: Dropping the lock between check and commit (`lock -> check -> drop -> .await charge -> lock -> deduct`), or exposing a bare `release(id)` method—creates TOCTOU double-spend races, leaks reservations on panic/cancel, and lets a late `release(id)` clear a newer caller's reservation or clear an unknown-outcome charge!
- **First Bounded Patch**: Use an **owner-bound RAII guard** that switches phase **before** sending (`enter_sent()`): `Drop` auto-releases *only* in `PreSend` (confirmed unsent), and automatically retains `OutcomeUnknown` if cancelled or dropped after entering the send window! For cross-process/restart safety, pair with a remote idempotency key. Never `.lock().unwrap()` inside `Drop`:

```rust
use std::collections::HashMap;
use std::sync::Mutex;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Slot { InFlight, OutcomeUnknown }

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase { PreSend, Sent, Finalized }

pub struct OrderGate(Mutex<HashMap<String, Slot>>);

pub struct Guard<'a> { gate: &'a OrderGate, key: String, phase: Phase }

impl Drop for Guard<'_> {
    fn drop(&mut self) {
        let mut map = self.gate.0.lock().unwrap_or_else(|e| e.into_inner());
        match self.phase {
            Phase::PreSend => { map.remove(&self.key); } // Confirmed unsent: safe to release
            Phase::Sent => { map.insert(self.key.clone(), Slot::OutcomeUnknown); } // Cancelled post-send
            Phase::Finalized => {}
        }
    }
}

impl Guard<'_> {
    pub fn enter_sent(&mut self) { self.phase = Phase::Sent; }
    pub fn finish_confirmed(mut self) {
        self.phase = Phase::Finalized;
        let mut map = self.gate.0.lock().unwrap_or_else(|e| e.into_inner());
        map.remove(&self.key);
    }
}

impl OrderGate {
    pub fn new() -> Self { Self(Mutex::new(HashMap::new())) }
    pub fn try_reserve(&self, key: &str) -> Option<Guard<'_>> {
        let mut map = self.0.lock().unwrap_or_else(|e| e.into_inner());
        if map.contains_key(key) { return None; }
        map.insert(key.to_owned(), Slot::InFlight);
        Some(Guard { gate: self, key: key.to_owned(), phase: Phase::PreSend })
    }
}

let gate = OrderGate::new();
let g1 = gate.try_reserve("ord-1").unwrap();
assert!(gate.try_reserve("ord-1").is_none()); // Concurrent caller blocked
drop(g1); // Dropped before send: safely released
let mut g2 = gate.try_reserve("ord-1").unwrap();
g2.enter_sent();
drop(g2); // Cancelled/dropped while awaiting reply: retains OutcomeUnknown automatically!
assert!(gate.try_reserve("ord-1").is_none());
```

- **Failure to Provoke**: Test concurrent entry while reserved, pre-send drop release, **post-send cancellation/drop** retaining `OutcomeUnknown`, and mutex poison policy.

---

## 2. Cancellation-as-Drop & Partial Progress Loss

- **Trigger & Root Trace**: Dropping an in-flight future (timeout, `select!` losing branch, disconnect) corrupts a framed stream or loses buffered bytes.
- **Do-Nothing Gate**: If cancelling always closes the entire connection/session, per-operation cancellation safety inside it is unnecessary.
- **Plausible Wrong Turn**: Hoisting `buf` outside `select!` while recreating `read_exact(&mut buf)` on every loop—each restart resets offset to 0, overwriting bytes already read (L1 [io-and-buffering.md](../../rust-reference/references/semantics/io-and-buffering.md)). Also avoid `Vec::drain(..n)` (O(N) shift per frame) and unbounded buffers (DoS).
- **First Bounded Patch**: Store bytes in a bounded `VecDeque<u8>` (head `drain` does not shift the tail) so progress survives restarts; close the connection if the buffer limit is exceeded:

```rust
use std::collections::VecDeque;

const MAX_BUFFERED: usize = u16::MAX as usize + 2; // Fits max u16 payload (65,535) + 2-byte header

pub struct FrameBuffer { buf: VecDeque<u8> }

impl FrameBuffer {
    pub fn new() -> Self { Self { buf: VecDeque::new() } }

    pub fn push_bytes(&mut self, chunk: &[u8]) -> Result<(), &'static str> {
        if chunk.len() > MAX_BUFFERED.saturating_sub(self.buf.len()) {
            return Err("buffer limit exceeded"); // Caller must close connection
        }
        self.buf.extend(chunk);
        Ok(())
    }

    pub fn try_next_frame(&mut self) -> Option<Vec<u8>> {
        if self.buf.len() < 2 { return None; }
        let len = u16::from_be_bytes([self.buf[0], self.buf[1]]) as usize;
        if self.buf.len() < 2 + len { return None; }
        let frame = self.buf.iter().skip(2).take(len).copied().collect();
        self.buf.drain(..2 + len);
        Some(frame)
    }
}

let mut fb = FrameBuffer::new();
fb.push_bytes(&[0x00]).unwrap(); // Half header before simulated cancellation
assert_eq!(fb.try_next_frame(), None);
fb.push_bytes(&[0x02, b'o', b'k', 0x00, 0x01, b'!']).unwrap();
assert_eq!(fb.try_next_frame(), Some(b"ok".to_vec()));
assert_eq!(fb.try_next_frame(), Some(b"!".to_vec()));
```

- **Failure to Provoke**: In real async code, cancel a live `Future` mid-header and mid-payload (verifying no bytes already read from the stream are discarded before saving into `FrameBuffer`), test max-length `u16` frames (or reject oversized headers explicitly if protocol caps are smaller), truncated EOF handling, and `MAX_BUFFERED + 1` rejection.

---

## 3. Blocking Work Inside Async Contexts

- **Trigger & Root Trace**: Synchronous `std::fs`, `std::thread::sleep`, blocking FFI/DB calls, or heavy CPU loops inside `async fn` starve executor worker threads and spike tail latency.
- **Alternative Simplification**: If the program is a CLI/batch job with no concurrent network I/O, **remove async** and use plain synchronous code + `std::thread`.
- **Plausible Wrong Turn**: Wrapping `std::fs::read` inside `async fn load() { std::fs::read(...) }`—still blocks the executor thread synchronously.
- **First Bounded Patch**: Offload blocking/CPU work to the runtime's blocking pool (e.g., `spawn_blocking` if already present) or a dedicated OS worker thread + bounded channel. Never call blocking `send()` or `join()` on async executor threads.

---

## 4. Channels, Backpressure & Shutdown Ownership

- **Trigger & Root Trace**: Refactoring a lock into a worker + channel passes unit tests but OOMs under load or drops/hangs in-flight work on shutdown.
- **Do-Nothing Gate**: For fast synchronous access to small in-memory state, keep a `Mutex`/`RwLock`—do not spawn an actor task.
- **Plausible Wrong Turn**: Unbounded `mpsc::channel()` + detached worker—removes backpressure until OOM and leaves no owner to observe panics or drain queued work.

```rust
use std::sync::mpsc::{self, TrySendError};
use std::thread;

let (tx, rx) = mpsc::sync_channel::<u32>(2);
assert!(tx.try_send(1).is_ok());
assert!(tx.try_send(2).is_ok());
// Deterministic backpressure check before consumer drains:
assert!(matches!(tx.try_send(3), Err(TrySendError::Full(3))));

let worker = thread::spawn(move || -> Vec<u32> {
    rx.iter().map(|job| job * 10).collect() // Test sink; production workers must not retain all outputs
});
tx.send(3).unwrap(); // Blocking wait policy (never call on async executor threads)
drop(tx);            // Signal shutdown; worker drains remaining items before exiting
assert_eq!(worker.join().unwrap(), vec![10, 20, 30]);
```

- **Failure to Provoke**: Enforce one global lock order if multiple locks exist; test full-queue rejection, shutdown with work queued (and check for leaked sender clones that prevent `rx` from closing), and worker-panic propagation.
