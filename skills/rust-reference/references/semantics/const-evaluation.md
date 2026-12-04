# `const` Evaluation, `static`, Promotion & Const Generics

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`; newer lints/APIs noted inline). Use when choosing between `const` and `static`, writing `const fn` or inline `const {}` blocks, diagnosing const-promotion borrow errors, or hitting const-generic expression limits.
- **SSOT Link**: `const_item_interior_mutations` warn-by-default lint (1.93.0): [`../releases/1.90-1.94.md`](../releases/1.90-1.94.md); inferred const generics `_` (1.89.0): [`../releases/1.85-1.89.md`](../releases/1.85-1.89.md).
- **Official References**:
  - [Rust Reference: Constant Evaluation](https://doc.rust-lang.org/reference/const-eval.html)
  - [Rust Reference: Constant Items](https://doc.rust-lang.org/reference/items/constant-items.html)
  - [Rust Reference: Static Items](https://doc.rust-lang.org/reference/items/static-items.html)
  - [Rust Reference: Const Generics](https://doc.rust-lang.org/reference/items/generics.html#const-generics)

---

## 1. `const` Inline Duplication vs. `static` Single Address

- **Exact Rule**:
  - A **`const`** item is **inlined/duplicated** at every use site and has **no guaranteed unique memory address**.
  - A **`static`** item has a **single fixed memory location** for the entire program lifetime (`'static`), requires `Sync` (for immutable `static`), and is never dropped at program exit. For runtime-initialized globals (e.g., heap collections), use `LazyLock` / `OnceLock`.
- **High-Frequency Trap (`const` with Interior Mutability)**: Putting `AtomicUsize`, `Mutex`, or `OnceLock` in a `const` compiles, **but every reference to it creates a fresh temporary copy**—mutations are silently lost! (Warned by `const_item_interior_mutations` starting in Rust 1.93.0.)

```rust
use std::sync::atomic::{AtomicUsize, Ordering};

// BUG: Each use of `BAD_COUNTER` gets a fresh temporary `AtomicUsize(0)`!
const BAD_COUNTER: AtomicUsize = AtomicUsize::new(0);

// Correct: Single shared memory address.
static GOOD_COUNTER: AtomicUsize = AtomicUsize::new(0);

fn const_vs_static_demo() {
    BAD_COUNTER.fetch_add(1, Ordering::Relaxed);
    assert_eq!(BAD_COUNTER.load(Ordering::Relaxed), 0); // mutation was lost!

    GOOD_COUNTER.fetch_add(1, Ordering::Relaxed);
    assert_eq!(GOOD_COUNTER.load(Ordering::Relaxed), 1);
}
```

---

## 2. `const fn` & Inline `const { ... }` Blocks

- **`const fn` dual execution**: A `const fn` can run both at compile time (inside `const`/`static`/array lengths) and at runtime. Calling a `const fn` in a normal expression runs it at **runtime** unless wrapped in a `const { ... }` block or assigned to a `const` item.
- **Inline `const { ... }` (stabilized in Rust 1.79.0)**:
  - Forces **compile-time evaluation** even inside runtime code (e.g., `[const { None }; 64]` to initialize arrays of non-`Copy` types, or compile-time assertions `const { assert!(size_of::<T>() <= 16); }`).
  - A panic inside an evaluated `const { ... }` block is a **compile-time error**, not a runtime panic.
  - Note: Inside a generic function, an inline `const { ... }` block can depend on outer type/const generic parameters (`const { assert!(N > 0); }`), whereas an inner `const ITEM: ...` item cannot.
- **Current `const fn` boundaries**: Cannot call non-`const` trait methods (even on `T: PartialEq` / `T: Default`), cannot persist heap allocations past const-eval, and cannot read `extern static` or mutable/interior-mutable runtime statics or call FFI. (Note: reading ordinary immutable `static` values in `const` contexts *is* permitted, and since Rust 1.90 constants may hold references to existing interior-mutable `static`s, though such constants remain ineligible for constant patterns.)

---

## 3. Constant Promotion Rules (`&expr` -> `&'static T`)

- **Exact Rule**: Rust automatically promotes certain rvalue expressions behind `&` (e.g., `let r: &'static i32 = &(1 + 2);`) into anonymous `'static` memory. Unlike [temporary lifetime extension](./evaluation-and-drop.md) (which extends a temporary only to the enclosing block), const promotion yields a true `'static` reference.
- **What Disables Promotion** (resulting in a normal temporary that fails `E0597`/`E0716` if borrowed as `'static`):
  1. Values containing **`UnsafeCell`** (interior mutability) or concrete values requiring **non-trivial `Drop`** (note: promotion inspects the *concrete value* where possible—e.g. `&None::<String>` has nothing to drop and promotes, whereas `&String::new()` and even `&const { String::new() }` still need drop and fail with `E0716`).
  2. Calls to **`const fn` that might panic** or are not guaranteed infallible—promotion is conservative to avoid turning unreachable runtime panics into compile errors.
  3. Operations that can fail at runtime (e.g., `1 / x`, out-of-bounds indexing).
- **Fix when promotion does not fire**: Bind an explicit `const VAL: T = ...;` or `&const { ... }` (yields `'static` when the value has neither interior mutability nor non-trivial `Drop`), or use a `static`.

---

## 4. Const Generics Stable Boundaries

- **Allowed parameter types**: Primitive integers (`u8`..`u128`, `i8`..`i128`, `usize`, `isize`), `bool`, and `char`. Floating-point types, `&str`, structs, and enums are **not** yet permitted as stable const generic parameters.
- **No generic const arithmetic in signatures**: Expressions combining const generic parameters in type positions (such as `fn concat<const A: usize, const B: usize>() -> [u8; A + B]`) are **unstable** on stable Rust.
  - *Workarounds*: Return a `Vec<u8>` / slice, pass a third const parameter `const OUT: usize` with a `const { assert!(OUT == A + B); }` check, or restructure around slices.
- **Inferred const arguments (`_`)**: Allowed in expressions/local types starting in **Rust 1.89.0** (`[false; _]`), but still disallowed in function signatures.
