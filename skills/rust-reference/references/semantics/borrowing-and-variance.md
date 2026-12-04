# Borrowing, Reborrowing, Closure Capture & Variance

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when diagnosing NLL conditional-return borrow errors (`E0499`/`E0502`), unexpected `&mut` moves (`E0382`), closure over-capturing, lifetime invariance errors (`&mut &'a T`), `PhantomData` variance/auto-trait choices, `T: 'static` misunderstandings, or `dyn Trait` default lifetime errors.
- **Related SSOT Links**:
  - Drop Check (`dropck`) rules: [`evaluation-and-drop.md`](./evaluation-and-drop.md)
  - `#[repr(packed)]` alignment rules: [`memory-layout-and-ub.md`](./memory-layout-and-ub.md)
- **Official References**:
  - [Rust Reference: Subtyping and Variance](https://doc.rust-lang.org/reference/subtyping.html)
  - [Rust Reference: Type Coercions](https://doc.rust-lang.org/reference/type-coercions.html)
  - [Rust Reference: Default Trait Object Lifetimes](https://doc.rust-lang.org/reference/lifetime-elision.html#default-trait-object-lifetimes)
  - [Rust Reference: Closure Capture Precision](https://doc.rust-lang.org/reference/types/closure.html#capture-precision)
  - [The Rustonomicon: Subtyping and Variance](https://doc.rust-lang.org/nomicon/subtyping.html)
  - [The Rustonomicon: PhantomData](https://doc.rust-lang.org/nomicon/phantom-data.html)

---

## 1. NLL Boundary: Conditional Return of a Borrow

- **Exact Rule**: Current Non-Lexical Lifetimes (NLL) ties a borrow that escapes via `return` to the entire function's return lifetime `'a`—even along branches that do **not** return it (a known NLL limitation that future Polonius addresses).

```rust
use std::collections::HashMap;

// Fails under NLL -> E0499 (`*map` borrowed mutably more than once):
// fn get_or_default<'a>(map: &'a mut HashMap<u32, String>, k: u32) -> &'a mut String {
//     if let Some(v) = map.get_mut(&k) { return v; }
//     map.entry(k).or_insert_with(|| String::from("default"))
// }

// Compiles: use `entry` directly (or check `contains_key` before borrowing for return).
fn get_or_default<'a>(map: &'a mut HashMap<u32, String>, k: u32) -> &'a mut String {
    map.entry(k).or_insert_with(|| String::from("default"))
}
```

- **Decision Rule**: Keep the existing signature when refactoring public APIs (use `entry` or a two-step `contains_key` + `get_mut`); only change the return type to an index/key when the signature is internal or caller-visible API changes are intended.

---

## 2. Two-Phase Borrows

- **Exact Rule**: For compiler-desugared mutable method calls like `vec.push(vec.len())`, Rust uses a **two-phase borrow**: `&mut vec` is *reserved* (allowing shared borrows during argument evaluation) and *activated* only when the method is entered.
- **Boundary**: Two-phase borrows do **not** apply to explicit `let r = &mut vec;` bindings or arbitrary free-function calls `f(&mut vec, vec.len())`.

```rust
fn two_phase_demo() {
    let mut v = vec![1, 2, 3];
    v.push(v.len()); // Compiles via two-phase borrow

    // Fails -> E0502:
    // let r = &mut v;
    // r.push(v.len());
}
```

---

## 3. Coercion Sites, Implicit Reborrowing vs. Moving `&mut T`

- **Exact Rule**: Implicit type coercions (reborrowing `&mut T` -> `&mut *r`, deref coercions `&String` -> `&str`, unsized coercions `&[T; N]` -> `&[T]`, reference downgrades `&mut T` -> `&T`) occur **only at coercion sites** where the expected type is explicitly known (typed `let` bindings, concrete function/method parameters, `const`/`static` items, struct fields, return expressions)—**not** at unconstrained generic parameters `U`.
- **`&mut T` is NOT `Copy`**: At a coercion site expecting `&mut T`, Rust inserts an implicit **reborrow** (`&mut *r`), keeping `r` usable afterward. When passed to a **generic parameter `U`**, no coercion occurs—`r` is **moved** (`E0382` on later use), and `&String` will **not** deref-coerce to `&str` unless `U` is constrained or typed explicitly.

```rust
fn takes_mut(x: &mut i32) { *x += 1; }
fn takes_generic<U>(_x: U) {}

fn reborrow_demo(r: &mut i32) {
    takes_mut(r);           // coercion site: implicit reborrow `&mut *r`
    takes_generic(&mut *r); // generic param: explicit reborrow required; passing `r` moves it (E0382)
    *r += 1;
}
```

---

## 4. Disjoint Closure Capture & Fallback Triggers

- **Exact Rule**: Since Edition 2021, closures attempt to capture disjoint struct/tuple fields rather than whole variables, **but path splitting stops** (capturing the parent) at:
  1. **Custom `Deref` / `DerefMut`** (e.g., `MutexGuard`, `RefMut`; note that even `Box<T>` may be captured whole when moving out of it in certain patterns).
  2. **Array/slice indexing**, **`union` fields**, and **raw-pointer dereferences**.
  3. **`#[repr(packed)]` struct fields** (creating references to packed fields is UB; see [`memory-layout-and-ub.md`](./memory-layout-and-ub.md)).
  4. **Moving a field out of a `Drop` type** (`E0509` if partial move invalidates `Drop`), or **`move` closures traversing a reference** (may capture the reference itself rather than taking ownership of the referent).
- **Forcing whole-value capture**: To keep a `Drop` guard alive inside a `move` closure without using its fields, bind `let _ = &guard;` inside the closure.

---

## 5. Subtyping, Variance & `PhantomData<T>`

Subtyping in Rust exists **only** for lifetimes (`'long: 'short` means `'long` is a subtype of `'short`), higher-ranked function pointers, and higher-ranked trait objects (e.g., `dyn for<'a> Fn(&'a T)`).

### Variance Quick Table

| Type Constructor | Variance over `'a` | Variance over `T` |
|---|---|---|
| `&'a T` | Covariant | Covariant |
| `&'a mut T` | Covariant | **Invariant** |
| `Box<T>`, `Vec<T>`, `[T]`, `*const T` | — | Covariant |
| `*mut T`, `UnsafeCell<T>`, `Cell<T>`, `RefCell<T>`, `Mutex<T>` | — | **Invariant** |
| `fn(T) -> U` | — | **Contravariant** in `T`, Covariant in `U` |

- **Classic Invariance Failure**: `&mut &'static str` is **not** a subtype of `&mut &'a str`, because `T` inside `&mut T` is **invariant**—otherwise a callee could store a short-lived `&'a str` into a `&'static str` slot (`E0597`).

### `PhantomData` Summary (Variance, Auto Traits & `dropck`)

| Marker Type | Variance in `T` | `Send` / `Sync` | `PhantomData`-Induced `dropck` Ownership |
|---|---|---|---|
| `PhantomData<T>` | Covariant | Same as `T` | **Yes** (acts as owning `T`) |
| `PhantomData<fn() -> T>` | Covariant | Always `Send + Sync` | No |
| `PhantomData<fn(T)>` | Contravariant | Always `Send + Sync` | No |
| `PhantomData<fn(T) -> T>` | **Invariant** | Always `Send + Sync` | No |
| `PhantomData<*const T>` | Covariant | **Neither** (`!Send + !Sync`) | No |
| `PhantomData<*mut T>` | **Invariant** | **Neither** (`!Send + !Sync`) | No |
| `PhantomData<&'a T>` | Covariant in `'a`, `T` | Same as `&'a T` | No |
| `PhantomData<&'a mut T>` | Covariant in `'a`, **Invariant** in `T` | Same as `&'a mut T` | No |

> **Important `dropck` caveat**: The rightmost column describes whether `PhantomData` *itself* causes `dropck` to treat `T` as owned. If the enclosing struct defines its own `impl Drop`, `dropck` still enforces strict outlives constraints on the struct's parameters (see [`evaluation-and-drop.md`](./evaluation-and-drop.md) §4).

---

## 6. Default Trait Object Lifetimes & Common Lifetime Misjudgments

- **Item-level default trait object lifetimes** (function signatures, struct fields, type aliases): Determined by the **immediately enclosing type**:
  - `Box<dyn Trait>`, `Arc<dyn Trait>`, `Rc<dyn Trait>` -> `dyn Trait + 'static`.
  - `&'a dyn Trait`, `&'a mut dyn Trait` -> `dyn Trait + 'a`.
  - **`&'a Box<dyn Trait>` -> `&'a Box<dyn Trait + 'static>`** (enclosing type is `Box`, not `&'a`).
  - Inside a generic type declaring **multiple** lifetime bounds on `T` (e.g., `struct Wrap<'a, 'b, T: ?Sized + 'a + 'b>(&'a T, &'b ())`), `Wrap<'a, 'b, dyn Trait>` has **no** unique default and fails with **`E0228`**—write `dyn Trait + 'a` or `dyn Trait + '_` explicitly.
- **Expression-level exception**: Inside a function body, `let b: Box<dyn Trait> = ...;` can infer a non-`'static` lifetime from the initializer expression; the `'static` default applies to item signatures and definitions.
- **High-Frequency Lifetime Traps**:
  - **`T: 'static` does NOT mean `&'static T`**: `T: 'static` means `T` contains **no non-`'static` borrows** (e.g., owned `String` and `Vec<u8>` satisfy `'static` even if created locally and dropped soon).
  - **Method elision binds outputs to `&self`**: When a method takes `&self` and another reference `&str`, an elided output reference borrows `&self` by default—annotate explicitly if it borrows the other argument.
  - **No safe self-referential structs via lifetimes**: Lifetime annotations describe existing scopes; they never extend a field's lifetime so a struct can safely store a reference to another field of itself.
