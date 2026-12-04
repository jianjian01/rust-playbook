# Standard Library: Prelude & `Box<[T]>` Iteration

- **Applicability**: Crates defining or importing traits named `Future`/`IntoFuture` (or methods named `into_future`), and code calling `.into_iter()` on a boxed slice (`Box<[T]>`).
- **Key Differences**:
  1. `core::future::Future` and `core::future::IntoFuture` are in the Edition 2024 prelude.
  2. Calling `.into_iter()` via method syntax on `Box<[T]>` yields owned `T` in Edition 2024 instead of borrowed `&T`.
- **Official References**:
  - [Rust Edition Guide: Changes to the prelude](https://doc.rust-lang.org/edition-guide/rust-2024/prelude.html)
  - [Rust Edition Guide: `IntoIterator` for `Box<[T]>`](https://doc.rust-lang.org/edition-guide/rust-2024/intoiterator-box-slice.html)

## 1. Prelude Additions (`Future` & `IntoFuture`)

- **Classification**: Potential **compile error** (method-resolution ambiguity or trait-name conflict) in Edition 2024 (`rustc >= 1.85.0`).
- **What changed**: `core::future::Future` and `core::future::IntoFuture` are automatically in scope in every module.
- **Distinguish method lookup vs. trait name lookup**:
  - **Method candidate ambiguity**: If another trait in scope also defines an `into_future` method, calling `x.into_future()` becomes ambiguous (`E0034`) because `IntoFuture` is now in scope. Disambiguate via UFCS (`MyTrait::into_future(x)`).
  - **Trait name lookup**: Local definitions and ordinary imports (including a single `use other::*;` glob import of a custom `Future`) shadow the standard prelude in Rust's name resolution. Name breakage mainly occurs when code previously had no `Future`/`IntoFuture` in scope or relied on prelude lookup details; import the intended trait explicitly when disambiguation is needed.

## 2. `Box<[T]>` `IntoIterator`: Trait Stabilization vs. Method Resolution

Do **not** conflate when the trait implementation stabilized with when `.into_iter()` method resolution changed:

| Form | Edition 2021 (`rustc >= 1.80.0`) | Edition 2024 (`rustc >= 1.85.0`) | Ownership / Item Type |
|---|---|---|---|
| `for x in boxed_slice` | Moves `boxed_slice`, yields **`T`** | Moves `boxed_slice`, yields **`T`** | By-value (`IntoIterator` trait impl stabilized in **Rust 1.80.0**) |
| `IntoIterator::into_iter(boxed_slice)` | Moves `boxed_slice`, yields **`T`** | Moves `boxed_slice`, yields **`T`** | By-value (calls trait directly, available since **Rust 1.80.0**) |
| `boxed_slice.into_iter()` | Borrows via deref (`(&*boxed_slice).into_iter()`), yields **`&T`** | Moves `boxed_slice`, yields **`T`** | **Edition-dependent method resolution** |

### Minimal Comparison

```rust
fn boxed_slice_method_call() {
    let b: Box<[i32]> = Box::new([1, 2, 3]);
    let mut iter = b.into_iter();
    let first = iter.next().unwrap();
    // Edition 2021: `first: &i32` (and `b` is only borrowed, not moved)
    // Edition 2024: `first: i32`  (and `b` is moved into `iter`)
    let _ = first;
}
```

### Migration Decision Guide

- **If you want references (`&T`) without moving `Box<[T]>`**: Replace `b.into_iter()` with `b.iter()` (or `(&*b).into_iter()`). Works identically on all editions and Rust versions.
- **If you want owned values (`T`)**:
  - On Edition 2024 (`rustc >= 1.85`): `b.into_iter()` works directly.
  - On Edition 2021 with `rustc >= 1.80`: use `IntoIterator::into_iter(b)` or `for x in b`.
  - On `rustc < 1.80`: convert via `b.into_vec().into_iter()`.
- **Verification**: Compile a type assertion `let _: i32 = b.into_iter().next().unwrap();` with `--edition 2021` (fails: expected `i32`, found `&i32`) vs. `--edition 2024` (passes).
