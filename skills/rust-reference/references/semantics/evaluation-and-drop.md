# Evaluation Order, Temporary Extension, Drop Order & Early Exits

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`; individual features with newer MSRVs are noted inline). Use when diagnosing surprising operand evaluation order, `E0716` temporary lifetime errors, `Drop` ordering, `dropck` (`E0597`) failures, leak-safety soundness boundaries, or `?` vs. labeled-block early exits.
- **SSOT Links (Edition 2021 -> 2024 Deltas)**:
  - `if let` temporary scope: [`edition-2024/if-let-scope.md`](../edition-2024/if-let-scope.md)
  - Tail-expression temporary scope: [`edition-2024/tail-expression-scope.md`](../edition-2024/tail-expression-scope.md)
- **Official References**:
  - [Rust Reference: Compound Assignment Expressions](https://doc.rust-lang.org/reference/expressions/operator-expr.html#compound-assignment-expressions)
  - [Rust Reference: Destructors, Drop Scopes & Temporary Lifetime Extension](https://doc.rust-lang.org/reference/destructors.html#temporary-lifetime-extension)
  - [Rust Reference: Labeled Block Expressions](https://doc.rust-lang.org/reference/expressions/loop-expr.html#labelled-block-expressions)
  - [The Rustonomicon: Drop Check (`dropck`)](https://doc.rust-lang.org/nomicon/dropck.html)
  - [The Rustonomicon: Leaking](https://doc.rust-lang.org/nomicon/leaking.html)

---

## 1. Evaluation Order: Plain Ops vs. Assignment vs. Compound Assignment

- **Exact Rule**:
  - Function arguments, tuple/array/struct fields, and ordinary binary operators (`+`, `==`, etc.) evaluate **left to right**.
  - **Plain assignment (`lhs = rhs`)** evaluates **`rhs` first, then `lhs`**.
  - **Compound assignment (`lhs += rhs`, etc.) depends on pre-monomorphization types**:
    - When both operands are **known before monomorphization to be built-in primitive types** (e.g. concrete `i32`), **`rhs` evaluates before `lhs`**.
    - When resolved through **`AddAssign` / `*Assign` trait dispatch**—including a **generic `T: AddAssign` even when instantiated with `i32`**—it evaluates **`lhs` before `rhs`**.
    - Note: Rewriting `lhs += rhs` into an explicit `AddAssign::add_assign(&mut lhs, rhs)` call also loses implicit two-phase borrows on `lhs`.

```rust
use std::ops::AddAssign;

fn add_generic<T: AddAssign<i32>>(arr: &mut [T], log: &mut Vec<&'static str>) {
    arr[{ log.push("lhs_generic+="); 0 }] += { log.push("rhs_generic+="); 3 };
}

fn eval_order_demo() {
    let mut log = Vec::new();
    let mut prim = [0i32; 1];
    prim[{ log.push("lhs_="); 0 }] = { log.push("rhs_="); 1 };
    prim[{ log.push("lhs_prim+="); 0 }] += { log.push("rhs_prim+="); 2 };
    add_generic(&mut prim, &mut log);

    assert_eq!(log, ["rhs_=", "lhs_=", "rhs_prim+=", "lhs_prim+=", "lhs_generic+=", "rhs_generic+="]);
}
```

- **Decision Rule**: When refactoring expressions with side effects in both `lhs` and `rhs`, preserve the original order explicitly via `let` bindings rather than assuming left-to-right or right-to-left evaluation.

---

## 2. Temporary Lifetime Extension: Extending Expressions & Patterns

- **Exact Rule**: A temporary normally drops at the end of its enclosing statement. In a `let` statement, extension to the enclosing block is triggered by **either** an **extending pattern** (`ref x`, `ref mut x`, or composite patterns containing one) **or** an **extending expression** (e.g., `&expr`, `&mut expr`, struct/tuple/array constructors, block tail expressions).
- **Calls & Method Receivers**: The **return value** of a call can be extended by an outer `&` (e.g., `let r = &String::from("ok");`), **but** extension does **not** propagate *through* a function/method call's arguments or receiver (e.g., `.as_str()`, `.borrow()`).
  - Note: Direct tuple-variant/tuple-struct constructors such as `Some(&temp)` extend the temporary starting in **Rust 1.89.0** (calling the same constructor via a function pointer variable does not).

```rust
fn temporary_extension_demo() {
    // Extended: `&` directly borrows the return value of `String::from`.
    let s_ref: &String = &String::from("ok");
    assert_eq!(s_ref.len(), 2);

    // NOT extended: extension does not pass through `.as_str()`'s receiver -> E0716 when used!
    // let slice: &str = String::from("broken").as_str();
    // let _ = slice.len();
}
```

- **High-Frequency Temporary / RAII Traps**:
  - **`let _ = mutex.lock();` drops the new temporary immediately** (wildcard `_` does not bind a newly created rvalue, so it drops at `;`), whereas `let _guard = mutex.lock();` keeps it alive until block exit. By contrast, `let _ = existing_guard;` on an **already-bound variable** does *not* move or drop `existing_guard`—the lock stays held!
  - **`drop(&guard)` drops the shared reference, not `guard`**, leaving locks/handles held.
  - **`match` scrutinee temporaries live for the entire `match` expression** (e.g., `match mutex.lock().unwrap() { ... }` holds the lock across all arms).

---

## 3. Drop Order Rules & Panic-in-Drop

| Construct | Drop Order |
|---|---|
| Local variables in a block | **Reverse** declaration order (LIFO) |
| Struct fields & enum variant fields | **Declaration** order (top to bottom) |
| Tuple elements & array elements | **Index** order (`0`, `1`, `2`, ...) |
| Closure captures (2021+) | Unspecified between distinct captures; use explicit `drop(...)` if ordering matters |
| Function parameters | **Reverse** parameter list order (after function body locals have dropped) |
| Temporaries vs. locals in `if let` / tail expressions | Edition-dependent—see [`if-let-scope.md`](../edition-2024/if-let-scope.md) and [`tail-expression-scope.md`](../edition-2024/tail-expression-scope.md) |

- **Double-panic abort**: Panicking inside `Drop::drop` while the thread is already unwinding immediately **aborts the process**. Avoid unguarded panics in `Drop`.

---

## 4. Drop Check (`dropck`): Custom `Drop` & `Drop`-Bearing Fields

- **Exact Rule**: If a type `T` has a custom `Drop` impl, `dropck` conservatively assumes `T::drop` may observe any borrowed lifetimes in `T`, requiring them to **strictly outlive** `T`. If `T` has no custom `Drop` impl itself, `dropck` applies **per field**: only fields whose own type (recursively) implements `Drop` require the lifetimes *they* reference to strictly outlive `T` (e.g., `struct W<'a>(String, &'a u8)` does *not* force `'a` to strictly outlive `W`, whereas `struct Wrapper<'a>(DropHolder<'a>)` does).

```rust
struct RefHolder<'a>(&'a u8);
// Compiles: neither `RefHolder` nor its fields implement `Drop`.
fn works_without_drop() {
    let (mut holder, val);
    val = 10u8;
    holder = RefHolder(&val);
    let _ = holder.0;
}

struct DropHolder<'a>(&'a u8);
impl Drop for DropHolder<'_> {
    fn drop(&mut self) { let _ = *self.0; }
}
struct Wrapper<'a>(DropHolder<'a>); // No `impl Drop` on `Wrapper`, but field has `Drop`!
// Both `DropHolder` and `Wrapper` fail -> E0597 (`val` does not live long enough):
// fn fails_with_drop() {
//     let (mut w, val);
//     val = 10u8;
//     w = Wrapper(DropHolder(&val));
// }
```

- **Decision Rule**: Declare owned data **before** any `Drop`-bearing borrower in the same scope. (`#[may_dangle]` is nightly-only and requires `unsafe impl`.)

---

## 5. Leak Amplification: `Drop` Is Never a Soundness Guarantee

- **Exact Rule**: Safe Rust permits skipping destructors via `std::mem::forget`, `ManuallyDrop::new`, or `Rc`/`Arc` reference cycles. Therefore, **any `unsafe` abstraction whose memory safety depends on `Drop::drop` inevitably running is unsound**.
- **Design Consequence**: Proxy/guard types that temporarily break an invariant of another collection (such as `Vec::drain`) must either restore a memory-safe (possibly leaked/truncated) state *before* yielding control to user code, or use a closure-scoped API (`std::thread::scope`) where the library controls teardown.

---

## 6. Early Exit Boundaries: `?` Propagation vs. Labeled Blocks

- **Exact Rule**:
  - `?` desugars to an early `return` from the **innermost enclosing function, closure, or `async` block**—it does **not** exit only a labeled block `'blk: { ... }`.
  - Labeled blocks (`'blk: { ... break 'blk val; }`) exit early via `break 'blk expr`.
  - On any early exit (`return`, `?`, `break 'blk`, or panic unwind), **all initialized locals in exited scopes drop in LIFO order**.

```rust
fn question_mark_exits_function() -> Result<i32, &'static str> {
    let _val: i32 = 'blk: {
        let x = Err("boom")?; // returns Err("boom") from the FUNCTION, not `'blk`
        break 'blk x;
    };
    Ok(_val)
}
```

- **Decision Rule**: To scope early error exits locally without returning from the outer function, use an immediately invoked closure `(|| -> Result<_, _> { ... })()` or explicit `match` / `let ... else { break 'blk ...; }` inside a labeled block.
