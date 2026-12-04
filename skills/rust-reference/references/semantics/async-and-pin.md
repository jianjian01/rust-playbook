# `async` State Machines, `Pin` Contracts & `Future` Semantics

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when diagnosing `!Send` errors across `.await`, implementing `Pin` projections or `Drop` for `!Unpin` types, implementing `Future::poll` / `Waker`, reasoning about cancellation-as-drop, or hitting `async fn in trait` (AFIT) boundaries.
- **SSOT Links**:
  - `async` closures (`async || {}` / `AsyncFn*`, stabilized in 1.85.0): [`../releases/1.85-1.89.md`](../releases/1.85-1.89.md)
  - Leak safety (`mem::forget` vs. storage reuse): [`evaluation-and-drop.md`](./evaluation-and-drop.md) §5
- **Official References**:
  - [`std::pin` Module Documentation (Structural Pinning & Drop Guarantee)](https://doc.rust-lang.org/std/pin/index.html)
  - [`core::future::Future`](https://doc.rust-lang.org/std/future/trait.Future.html)
  - [Rust Reference: `await` Expressions](https://doc.rust-lang.org/reference/expressions/await-expr.html)

---

## 1. `async` State-Machine Capture & `!Send` Across `.await`

- **Exact Rule**: An `async fn` / `async` block desugars to a coroutine state machine capturing its **initial arguments/captures** plus any local variables that remain live across `.await` points (including `Drop`-bearing locals whose drop scope crosses `.await`). The generated `Future` is `Send` only if all captured state is `Send`.
- **High-Frequency Traps**:
  1. **Confine `!Send` `Drop` locals in an inner `{ ... }` block**: Even if a `!Send` `Drop` value (`Rc<T>`, `MutexGuard<'_, T>`, `Ref<'_, T>`) is never used after `.await`—and **even if you call `drop(guard)` explicitly before `.await`**—the compiler's generator liveness analysis may still reject the future as `!Send`! Ending its lexical scope in an inner `{ ... }` block is the reliable fix. (Note: non-`Drop` `!Send` values like `*const T` that are unused after `.await` may not be captured, whereas an `async fn` taking a `!Send` parameter like `Rc` is `!Send` even with zero `.await`s.)
  2. **Futures are lazy**: Calling an `async fn` does nothing until polled by an executor.
  3. **Recursive `async fn`**: Direct recursion produces an infinite-size future (`E0733`); box the recursive call (`Box::pin(...)`).
  4. **`std::sync::MutexGuard` is unconditionally `!Send`** (on all platforms, for portability) and holding it across `.await` risks deadlocks on multi-task executors.

```rust
use std::rc::Rc;

async fn yield_now() {}

// Compiles as `Send`: `rc` is confined to an inner block before `.await`.
async fn send_safe() {
    {
        let rc = Rc::new(1);
        let _ = *rc;
    }
    yield_now().await;
}

// NOT `Send`: `rc` stays in lexical scope across `.await` even though unused after!
// async fn not_send() {
//     let rc = Rc::new(1);
//     let _ = *rc;
//     yield_now().await;
// }
```

- **Reusing `Pin<&mut T>`**: `Pin<&mut T>` is not `Copy` (even when `T: !Unpin`); call `pinned.as_mut()` to reborrow it across multiple polls or calls.

---

## 2. `Pin<P>`, `Unpin` & Structural Pinning Rules

- **Core Meaning of `Pin<P>`**:
  - `Pin<P>` wraps a pointer `P` (`&mut T`, `Box<T>`, etc.) and enforces the **drop guarantee**: once a `!Unpin` value is pinned, **its memory cannot be moved, deallocated, or repurposed until `Drop::drop` has run**.
  - **Most Rust types are `Unpin` by default** (`Unpin` is an auto trait). For `T: Unpin`, `Pin<&mut T>` imposes **no** movement restriction at all (`Pin::into_inner` / `get_mut` are safe). Types opt out via `PhantomPinned` (or `async` blocks / coroutines).
  - **Leaking a pinned value** (`mem::forget(Box::pin(x))`) is safe because the storage is never reused; **wrapping a pinned `!Unpin` value in `ManuallyDrop` and reusing/freeing its stack or heap storage without dropping it is UB**.

### Structural Pinning Iron Laws (When Writing Manual Pin Projections)

If a struct `S` exposes a pinned field as `Pin<&mut Field>` (structural pinning), **all** of the following must hold:
1. **`S` must NOT be `#[repr(packed)]`**: Compiler-generated drops of packed structs may move fields, violating the pin guarantee.
2. **`S` must only be `Unpin` if all structurally pinned fields are `Unpin`** (never write an unconditional `impl Unpin for S`).
3. **Never allow moving out of a structurally pinned field once `S` is pinned** (including inside `Drop::drop(&mut self)`, where you receive `&mut self`—never move structurally pinned fields; construct `unsafe { Pin::new_unchecked(self) }` if needed).
4. **Drop & unwind guarantee**: Never allow `S` to be deallocated/repurposed without dropping structurally pinned fields—including if one field's `Drop::drop` panics while unwinding (other pinned fields must still be dropped before their storage is freed or reused).

- **Decision Rule**: Prefer `core::pin::pin!` (for stack pinning) or `Box::pin` over hand-written `Pin::new_unchecked`, and use `pin-project-lite` / `pin-project` rather than manual `unsafe` pin projections when available.

---

## 3. `Future::poll`, `Waker` & Cancellation-as-Drop

- **`Poll::Pending` Waker contract**: Returning `Poll::Pending` without ensuring the latest `cx.waker()` (or an equivalent/cloned waker) will be woken when progress is possible can leave the task **stalled indefinitely**. Always update to the latest `cx.waker()` on each poll because a task can migrate across executors; also tolerate spurious wakeups where `poll` still returns `Poll::Pending`.
- **Polling after `Poll::Ready`**: Behavior is logically unspecified—standard `async fn` futures panic (`async fn resumed after completion`). Because `Future::poll` is a **safe** method, custom `Future` implementations must **never cause UB or memory unsafety** if polled again after returning `Poll::Ready`.
- **Cancellation = `Drop` at any `.await`**: Dropping a `Future` destroys only the state owned by that future immediately at its current `.await` point (independent spawned tasks keep running). Any cleanup code written *after* `.await` will **never execute** on cancellation; use RAII drop guards for invariants that must be restored on cancellation.

---

## 4. `async fn in trait` (AFIT) Boundaries

- **Exact Rules** (stabilized in Rust 1.75.0):
  1. `async fn` in a trait desugars to a method returning an opaque `impl Future<Output = T>` (RPITIT) with **no `Send` bound by default**.
  2. Callers needing `Send` futures (e.g., spawning onto a multi-threaded executor) cannot add `+ Send` to an `async fn` trait method directly; either use explicit `fn foo(&self) -> impl Future<Output = T> + Send` (and `+ use<..>` where needed on `rustc >= 1.87`) or an ecosystem trait-return-bound pattern.
  3. An `async fn` trait method without `where Self: Sized` makes the trait **not `dyn`-compatible** (RPITIT cannot go in a vtable; adding `where Self: Sized` keeps the trait `dyn`-compatible, or use a boxed `Pin<Box<dyn Future<Output = T> + '_>>`, adding `+ Send` when callers require it).
