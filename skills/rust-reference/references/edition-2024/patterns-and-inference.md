# Pattern Matching & Never Type Fallback

- **Applicability**: Patterns combining match ergonomics with `mut` / `ref` / `&` modifiers, and generic code with unconstrained diverging expressions (`panic!()`, `return`, `continue`, `!`).
- **Key Differences**:
  1. Edition 2024 rejects ambiguous match-ergonomics combinations where `mut`, `ref`, `ref mut`, or `&` patterns interact with an active non-value default binding mode.
  2. Unconstrained never-type (`!`) inference variables fall back to `!` instead of `()` (Edition 2024 starting in `rustc 1.85.0`, and **all editions starting in `rustc 1.100.0`**).
- **Official References**:
  - [Rust Edition Guide: Match ergonomics reservations](https://doc.rust-lang.org/edition-guide/rust-2024/match-ergonomics.html)
  - [Rust Edition Guide: Never type fallback change](https://doc.rust-lang.org/edition-guide/rust-2024/never-type-fallback.html)
  - [Rust 1.92.0 Release Announcement (`never_type_fallback_flowing_into_unsafe`)](https://blog.rust-lang.org/2025/12/11/Rust-1.92.0/)

## 1. Match Ergonomics Reservations

- **Classification**: **Compile error** in Edition 2024 (`rustc >= 1.85.0`).
- **Why it changed**: In Edition 2018/2021, writing `mut` on a binding inside an implicit `ref` / `ref mut` default binding mode silently **reset the binding mode back to `move` (by-value)**, changing the binding's *type* from `&T` to `T` instead of making a mutable reference binding.

### Minimal Comparison (Explicit Binding Types)

```rust
fn binding_types_demo() {
    let opt: &Option<i32> = &Some(10);

    // Works in both 2021 and 2024:
    // default binding mode becomes `ref`, so `x: &i32`.
    if let Some(x) = opt {
        let _: &i32 = x;
    }

    // Edition 2021: compiles, `mut` resets binding mode to by-value copy -> `x: i32`!
    // Edition 2024: COMPILE ERROR (cannot write `mut` when default binding mode is `ref`).
    // if let Some(mut x) = opt {
    //     let _: i32 = x;
    //     x += 1;
    // }
}
```

### Migration Choices (Preserve Intended Type)

- **If you wanted a mutable by-value copy (`x: i32`)**: match the outer reference explicitly so the default binding mode stays `move`:
  ```rust
  if let &Some(mut x) = opt {
      let _: i32 = x;
      x += 1;
  }
  ```
- **If you wanted a mutable binding to the reference (`mut x: &i32`)**: dereference explicitly or rebind inside the arm:
  ```rust
  if let Some(x) = opt {
      let mut x: &i32 = x;
      let _ = &mut x;
  }
  ```
- **Disallowed combinations in Edition 2024** (when default binding mode is already `ref` or `ref mut`):
  - Explicitly writing `mut`, `ref`, or `ref mut` on a binding.
  - Matching a `&` or `&mut` pattern while inside an implicit non-value binding mode (e.g., `if let Some(&x) = &Some(&1)` fails in 2024; write `if let &Some(&x) = &Some(&1)` to preserve `x: i32`, whereas `if let Some(x) = &Some(&1)` binds a different type `x: &&i32`).

## 2. Never Type (`!`) Fallback Change

- **Classification**: **Type-inference / compile-error change** when generic bounds depend on `()`.

### Version & Edition Boundary Matrix

| `rustc` Version | Edition 2021 Behavior | Edition 2024 Behavior |
|---|---|---|
| `1.85.0` – `1.91.x` | Fallback is `()` (future-incompat warnings on `dependency_on_unit_never_type_fallback` and `never_type_fallback_flowing_into_unsafe`) | Fallback is **`!`** (hard error `E0277` when `!` fails trait bounds); `never_type_fallback_flowing_into_unsafe` is **deny-by-default** |
| `1.92.0` – `1.99.x` | Fallback is `()`, **both** `dependency_on_unit_never_type_fallback` and `never_type_fallback_flowing_into_unsafe` promoted to **deny-by-default across all editions** (only compiles if explicitly `#[allow]`ed) | Fallback is **`!`**; `never_type_fallback_flowing_into_unsafe` is **deny-by-default** |
| `>= 1.100.0` | Fallback is **`!`** (hard error across **all editions**) | Fallback is **`!`** |

### Minimal Comparisons

#### A. Generic trait bound depending on `()`

```rust
fn make_default<T: Default>() -> T {
    T::default()
}

fn diverging_inference(flag: bool) {
    let _x = if flag {
        make_default() // unconstrained T: Default
    } else {
        return;        // type `!`
    };
}
```

- **Edition 2021 (`rustc 1.92–1.99`)**: Denied by default via `dependency_on_unit_never_type_fallback` (falls back to `()` only if `#[allow]`ed).
- **Edition 2024 (`rustc >= 1.85`) and all editions (`rustc >= 1.100`)**: **Hard compile error (`E0277`)** — `the trait bound !: Default is not satisfied`.

#### B. Never-type fallback flowing into `unsafe` (Soundness Hazard)

```rust
fn zeroed_hazard(flag: bool) {
    // Unconstrained T flows into `std::mem::zeroed()` (UB if T becomes `!`, which is uninhabited!).
    let _x = if flag {
        unsafe { std::mem::zeroed() }
    } else {
        return;
    };
}
```

- **Why this is a soundness boundary**: Calling `std::mem::zeroed::<()>()` is valid, whereas `std::mem::zeroed::<!>()` is immediate **Undefined Behavior** (creating an uninhabited type).
- **Enforcement**: `never_type_fallback_flowing_into_unsafe` is **deny-by-default** in Edition 2024 (`rustc >= 1.85`) and across **all editions starting in `rustc 1.92.0`**.
- **Fix**: Always annotate the concrete type explicitly (e.g., `unsafe { std::mem::zeroed::<()>() }` or `let _x: () = ...`).

### Migration Decision Guide

- **Add an explicit type annotation** wherever a generic call (especially an `unsafe` generic like `mem::zeroed` / `transmute`) was only constrained by a diverging branch (`let _x: () = ...;` or turbofish `::<()>()`)—works identically across all editions and compiler versions.
- **Verification**: On `rustc 1.97.1`, `--edition 2021` denies both `diverging_inference` (`dependency_on_unit_never_type_fallback`) and `zeroed_hazard` (`never_type_fallback_flowing_into_unsafe`) by default; `--edition 2024` fails `diverging_inference` unconditionally with `E0277` (`!: Default`) and denies `zeroed_hazard` via `never_type_fallback_flowing_into_unsafe`. On `rustc >= 1.100`, `--edition 2021` also fails `diverging_inference` unconditionally with `E0277`.
