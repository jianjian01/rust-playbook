# RPIT Lifetime Capture Rules (`impl Trait` & `use<..>`)

- **Applicability**: Return-position `impl Trait` (RPIT) in free functions and inherent methods when migrating from Edition 2021 to Edition 2024 (`rustc >= 1.85.0`).
- **Key Difference**: In Edition 2024, RPIT captures **all in-scope generic parameters, including lifetimes**, by default (matching RPITIT in traits). In Edition 2021, RPIT captured type/const generics by default, but only captured lifetimes explicitly named in the return bounds.
- **Behavior to Preserve**: Existing public APIs whose callers drop an input borrow while keeping the returned opaque type alive.
- **Official References**:
  - [Rust Edition Guide: RPIT lifetime capture rules](https://doc.rust-lang.org/edition-guide/rust-2024/rpit-lifetime-capture.html)
  - [Rust Reference: Precise capturing (`use<..>`)](https://doc.rust-lang.org/reference/types/impl-trait.html#precise-capturing)

## Version & Compatibility Matrix

| Feature / Rule | Edition 2021 | Edition 2024 | MSRV (`rustc`) |
|---|---|---|---|
| Default RPIT lifetime capture | Only lifetimes mentioned in bounds | All in-scope lifetimes | 1.85.0 (for Edition 2024) |
| `+ use<..>` precise capturing syntax | Available | Available | 1.82.0 |

## Capturing a Lifetime vs. Holding a Reference

A return type **capturing** a lifetime `'a` in its opaque signature is distinct from the concrete return value actually **holding** a reference of lifetime `'a`:

- **Capture** is a type-level contract visible to callers: it tells the borrow checker the returned opaque type *may* depend on `'a`, so callers cannot drop or mutate the borrowed input while the return value lives.
- **Holding a reference** is an implementation detail of the function body.

Even if the function body completely ignores an input reference, Edition 2024 still captures its lifetime unless you opt out with `use<..>`.

### Minimal Comparison (Caller Impact)

```rust
fn values<'a>(label: &'a str, data: Vec<i32>) -> impl Iterator<Item = i32> {
    let _ = label; // concrete return value does NOT hold `label`
    data.into_iter()
}

fn caller() {
    let label = String::from("metrics");
    let iter = values(&label, vec![1, 2, 3]);
    drop(label); // <-- borrow-check divergence point
    let sum: i32 = iter.sum();
    assert_eq!(sum, 6);
}
```

- **Edition 2021**: Compiles (`'a` is not mentioned in `impl Iterator<Item = i32>`, so `iter` does not capture `'a`).
- **Edition 2024**: **Compile error (`E0505`)** — `cannot move out of label because it is borrowed`, because the RPIT signature implicitly captures `'a`.

### Opting Out with `use<..>`

```rust
// Compiles on both Edition 2021 (rustc >= 1.82) and Edition 2024 (rustc >= 1.85)
fn values<'a>(label: &'a str, data: Vec<i32>) -> impl Iterator<Item = i32> + use<> {
    let _ = label;
    data.into_iter()
}
```

- **Constraint on `use<..>`**: Every in-scope type and const generic parameter must currently be listed in `use<..>` (e.g., `+ use<T>`). Only lifetime parameters may be omitted.
- **Argument-position `impl Trait` (APIT) limitation**: A parameter written `x: impl Trait` introduces an anonymous type parameter that cannot be named inside `use<..>`. If you need `+ use<..>` on a function with APIT, convert the parameter to a named generic (`fn f<T: Trait>(x: T) -> impl Ret + use<T>`). See [Edition Guide: Argument-position `impl Trait`](https://doc.rust-lang.org/edition-guide/rust-2024/rpit-lifetime-capture.html#argument-position-impl-trait-apit).
- **Note on `+ 'static`**: Writing `-> impl Iterator<Item = i32> + 'static` proves the return value *outlives* `'static`, which allows dropping `label`, but it is stricter than `+ use<>` when type parameters `T` are not `'static`. Prefer `+ use<T>` over `+ 'static` when generic `T` may contain borrows.

## Migration Decision Guide

- **Add `+ use<..>`** when:
  - The function is part of a **public API** and callers previously relied on dropping/mutating an uncaptured input while holding the return value (removing capture preserves SemVer compatibility).
  - The function intentionally consumes owned data or only uses an input reference transiently (e.g., logging, metrics, key lookup) and you want to commit to never borrowing it.
- **Keep the Edition 2024 default capture** when:
  - The function is private or newly designed and *might* legitimately borrow from `&self` or input references in future revisions (capturing by default avoids a future SemVer-breaking signature change).
- **Verification**: Compile caller tests with `--edition 2021` vs. `--edition 2024` on the same `rustc` (`>= 1.85.0`) and check for `E0505` / `E0597` borrow errors at call sites.
