# `if let` Temporary Scope

- **Applicability**: Any `if let` expression (with **or without** an `else` / `else if` branch) whose scrutinee creates temporaries with meaningful `Drop` implementations (e.g., `MutexGuard`, `RwLockReadGuard`, `RefCell::borrow()`) or borrows that outlive the `if let` block.
- **Key Difference**: In Edition 2024, temporaries created in the `if let` scrutinee are dropped at the end of the `if let` **then-branch** (before any `else` branch executes, and before surrounding expressions continue). In Edition 2021, those temporaries remained alive until the end of the entire `if let ... else ...` expression (or enclosing statement), which can affect both `Drop` ordering without `else` and borrow-checking when returning a borrow from `if let` (`E0716`).
- **Behavior to Preserve**: Lock release timing, non-deadlocking `else` paths, borrow validity, and race-free state transitions when re-acquiring a lock.
- **Official References**:
  - [Rust Edition Guide: `if let` temporary scope](https://doc.rust-lang.org/edition-guide/rust-2024/temporary-if-let-scope.html)
  - [`std::sync::Mutex::lock` documentation](https://doc.rust-lang.org/std/sync/struct.Mutex.html#method.lock)

## Classification

- **Runtime behavior change** (not a compile error by itself, though it can fix deadlocks or expose TOCTOU races if code assumed the lock stayed held).
- **Baseline**: Edition 2024 (`rustc >= 1.85.0`).

## Minimal Comparison (Non-Blocking Lock Observation)

Using `Mutex::try_lock()` demonstrates the exact drop timing safely in both editions without deadlocking:

```rust
use std::sync::Mutex;

fn observe_else_lock_state(mutex: &Mutex<Option<i32>>) -> bool {
    let unlocked_in_else = if let Some(_v) = *mutex.lock().unwrap() {
        false
    } else {
        // True iff the scrutinee's MutexGuard was already dropped before `else`.
        mutex.try_lock().is_ok()
    };
    unlocked_in_else
}
```

> Note: Binding the `if let` result with a trailing `;` (or taking `mutex: &Mutex<_>` as a parameter) isolates `if let` temporary scope from [tail-expression temporary scope](./tail-expression-scope.md).

- **Edition 2021**: Returns `false` (`try_lock()` returns `Err(TryLockError::WouldBlock)` because the scrutinee's `MutexGuard` is still held throughout `else`). Calling `.lock()` again on the same thread here may either panic or deadlock (the standard library does not guarantee which).
- **Edition 2024**: Returns `true` (`try_lock()` succeeds because the scrutinee's `MutexGuard` dropped before entering `else`).

## Re-Locking & Concurrency Window (TOCTOU)

Dropping the guard before `else` eliminates single-threaded deadlocks, **but it opens a concurrency window** between the failed check in `if let` and re-acquiring the lock in `else`:

- **When you MUST re-check the condition after re-locking**:
  - Another thread could have mutated the shared state after the first guard dropped and before the second lock was acquired.
  - Example: checking `if let Some(v) = map.lock().unwrap().get(&k)` and then inserting in `else` without checking again can overwrite a value inserted concurrently by another thread.
- **Preferred pattern when atomicity is required**: Hold a single guard across both the lookup and the fallback mutation (e.g., bind `let mut guard = map.lock().unwrap();` before `if let`, or use `HashMap::entry`).

```rust
use std::collections::HashMap;
use std::sync::Mutex;

// Atomic across lookup and insert; identical behavior on 2021 and 2024.
fn get_or_insert(map: &Mutex<HashMap<u32, String>>, key: u32) -> String {
    let mut guard = map.lock().unwrap();
    guard.entry(key).or_insert_with(|| String::from("default")).clone()
}
```

## Migration Decision Guide

- **If `else` intentionally relied on the scrutinee temporary staying alive** (e.g., holding a guard, transaction, or RAII scope across `else`): bind the temporary to a `let` variable **before** the `if let`.
- **If `else` re-locks the same mutex/rwlock**:
  - Single-threaded or idempotent fallback: Edition 2024 makes it non-deadlocking.
  - Multi-threaded check-then-act: hoist the lock guard before `if let` or re-verify the invariant after re-locking.
- **Verification**: Run the `try_lock()` assertion under `--edition 2021` vs. `--edition 2024` on the same `rustc` (`>= 1.85.0`); both terminate cleanly with opposite boolean results.
