# Atomics, Memory Ordering & Synchronization Boundaries

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`; newer APIs like `Atomic*::update` in 1.95 are noted inline). Use when selecting atomic `Ordering`, reasoning about `atomic::fence`, mutating through `UnsafeCell<T>`, or avoiding non-obvious deadlocks in `RwLock` and `OnceLock`/`LazyLock`.
- **SSOT Links**:
  - `static mut` vs. atomics in Edition 2024: [`../edition-2024/unsafe.md`](../edition-2024/unsafe.md)
  - `Atomic*::update`/`try_update` (1.95.0): [`../releases/1.95-1.99.md`](../releases/1.95-1.99.md)
- **Official References**:
  - [`std::sync::atomic::Ordering`](https://doc.rust-lang.org/std/sync/atomic/enum.Ordering.html)
  - [`std::sync::atomic::fence`](https://doc.rust-lang.org/std/sync/atomic/fn.fence.html)
  - [The Rustonomicon: Atomics](https://doc.rust-lang.org/nomicon/atomics.html)
  - [`std::cell::UnsafeCell`](https://doc.rust-lang.org/std/cell/struct.UnsafeCell.html)
  - [`std::sync::RwLock`](https://doc.rust-lang.org/std/sync/struct.RwLock.html)

---

## 1. Atomic `Ordering` Exact Semantics & `SeqCst` Misconceptions

Rust's **atomic operations** currently follow the C++20 atomic memory model (without `consume`; Rust's full memory model is still being formalized). Synchronization is established when an `Acquire` load/RMW **reads the value written by a `Release` store/RMW (or a later RMW in its release sequence)** on the **same atomic object**.

| Ordering | Valid Operations | Synchronization Guarantee |
|---|---|---|
| `Relaxed` | All | Atomicity + per-variable modification order only; **no** happens-before for non-atomic memory |
| `Acquire` | Loads, RMW | Prevents later reads/writes in this thread from reordering before the load; synchronizes-with a `Release` store/RMW on the same atomic **only if this load observes its value (or release sequence)** |
| `Release` | Stores, RMW | Prevents earlier reads/writes in this thread from reordering after the store; synchronizes-with an `Acquire` load/RMW that observes this write |
| `AcqRel` | RMW only | Both `Acquire` (on read) and `Release` (on write); panics if passed to plain `load` or `store` |
| `SeqCst` | All | `Acquire`/`Release`/`AcqRel` plus a single global total order across **all `SeqCst` operations** (still requires read-from to synchronize non-atomic data!) |

- **High-Frequency Misjudgments**:
  1. **Read-from is mandatory (even for `SeqCst`)**: Using `Release`/`Acquire` or `SeqCst`/`SeqCst` does **not** automatically synchronize arbitrary threads—the `Acquire` load must actually observe the published value (e.g., if a `ready = true` flag is reused without resetting/synchronizing, observing a stale `true` causes a data race on non-atomic payload!).
  2. **Mixing `SeqCst` with `Relaxed` does NOT synchronize**: A `SeqCst` store paired with a `Relaxed` load establishes **no** happens-before relationship.
  3. **Data races & mixed-width overlapping atomics are UB**: Atomics never make unsynchronized non-atomic reads/writes legal, and unsynchronized overlapping atomic accesses of different widths (with a write) can also be UB.
  4. **`compare_exchange_weak` vs. `compare_exchange`**: `compare_exchange_weak` may fail **spuriously** even when the value matches (especially on LL/SC architectures like ARM/RISC-V). Use `_weak` inside a retry loop; use strong `compare_exchange` for a single non-looped attempt. Both return the current observed value in `Err(actual)`—do not issue a separate redundant `load`.
  5. **Failure ordering constraint**: In `compare_exchange(cur, new, success, failure)`, `failure` cannot be `Release` or `AcqRel` (panics at runtime).

```rust
use std::sync::atomic::{AtomicBool, Ordering};

// Publish-subscribe pair: synchronizes-with holds ONLY when `observe_flag` reads `true`.
fn publish_flag(ready: &AtomicBool) {
    // ... write non-atomic payload first ...
    ready.store(true, Ordering::Release);
}

fn observe_flag(ready: &AtomicBool) -> bool {
    if ready.load(Ordering::Acquire) {
        // ... safe to read non-atomic payload published before Release store ...
        true
    } else {
        false
    }
}
```

---

## 2. `atomic::fence` vs. Operation Ordering

- **Exact Rule**: A fence does **not** synchronize by itself—it must be paired with an atomic read-from relationship on the **same atomic object** (e.g., `Release` store observed by a `Relaxed` load followed by `fence(Ordering::Acquire)`, or `fence(Ordering::Release)` before a `Relaxed` store observed by an `Acquire` load).
- **Direction & Scope**: An `Acquire` fence prevents subsequent reads/writes (atomic **and non-atomic**) from moving before it; a `Release` fence prevents prior reads/writes (atomic **and non-atomic**) from moving after it. Useful on rare branches (e.g., `Arc::drop` runs `fence(Acquire)` only when the refcount hits 0).
- **Invalid fence**: `fence(Ordering::Relaxed)` panics.

---

## 3. `UnsafeCell<T>`: Sole Valid Entry to Shared-Reference Mutability

- **Exact Rule**: In Rust, **every** interior-mutability primitive (`Cell`, `RefCell`, `Mutex`, `RwLock`, `Atomic*`, `OnceLock`) is built on `UnsafeCell<T>`. Casting `&T` to `*const T as *mut T` and writing to memory **outside** an `UnsafeCell` is **immediate UB**—even in single-threaded code and even if no other `&T` reads it afterward.
- **Boundary**: `UnsafeCell<T>` disables the compiler's `noalias`/read-only assumption on `&UnsafeCell<T>`, but it provides **no** synchronization or aliasing protection on its own—you must still uphold `&mut T` exclusivity (no concurrent reads/writes or overlapping `&mut` references).

---

## 4. Non-Obvious Standard Synchronization Deadlocks

- **`RwLock::read()` is NOT guaranteed reentrant**: Acquiring a second `.read()` guard on the **same thread** while holding a first `.read()` guard can **deadlock** if another thread calls `.write()` in between on writer-preferring OS implementations (priority policy is platform-dependent and not guaranteed by `std`).
  ```text
  Thread 1: let _r1 = lock.read();
  Thread 2:                        let _w = lock.write(); // blocks, marks writer waiting
  Thread 1: let _r2 = lock.read(); // DEADLOCK on writer-preferring RwLock!
  ```
- **`OnceLock::get_or_init` / `LazyLock` recursive initialization**: Calling `get_or_init` (or dereferencing the same `LazyLock`) re-entrantly from inside its own initializer closure **deadlocks** (or panics on some implementations); never let a lazy initializer read itself directly or transitively.
- **`Mutex::lock()` reentrancy**: Acquiring the same `std::sync::Mutex` twice on the same thread may **deadlock or panic** (the standard library does not guarantee which).
