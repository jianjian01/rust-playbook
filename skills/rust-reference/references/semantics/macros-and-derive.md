# Macros, Fragment Opacity, `#[derive]` Bounds & Constant Patterns

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when diagnosing `macro_rules!` hygiene/path errors, forwarded metavariable matching failures, surprising `#[derive(...)]` generic bounds on `PhantomData<T>` or raw pointers, or `match` constant-pattern errors (`StructuralPartialEq`).
- **SSOT Links (Edition 2021 -> 2024 Deltas)**:
  - `:expr` vs. `:expr_2021`, `missing_fragment_specifier`, `gen`, guarded strings: [`../edition-2024/macros.md`](../edition-2024/macros.md)
  - Match ergonomics reservations & `!` fallback: [`../edition-2024/patterns-and-inference.md`](../edition-2024/patterns-and-inference.md)
- **Official References**:
  - [Rust Reference: Macros by Example (Metavariables & Hygiene)](https://doc.rust-lang.org/reference/macros-by-example.html)
  - [Rust Reference: Procedural Macros](https://doc.rust-lang.org/reference/procedural-macros.html)
  - [Rust Reference: `#[derive]` Attribute](https://doc.rust-lang.org/reference/attributes/derive.html)
  - [Rust Reference: Patterns (Constant Patterns)](https://doc.rust-lang.org/reference/patterns.html#path-patterns)

---

## 1. `macro_rules!` Mixed-Site Hygiene & `$crate`

- **Exact Rule**: `macro_rules!` uses **mixed-site hygiene** (proc macros use separate span-based hygiene):
  - **Hygienic (def-site)**: Local variable bindings (`let x = ...;`) and loop labels created inside the macro cannot accidentally capture or shadow caller locals—and caller code cannot reference macro-internal locals unless the identifier was passed in as a `$ident` argument.
  - **NOT hygienic (call-site)**: Items (`struct`, `fn`, `impl`), struct fields, methods, lifetimes, and `macro_rules!` definitions resolve at the call site.
  - **Exported macro paths**: Inside `#[macro_export]` macros, reference items from your own crate via **`$crate::path::Item`** and standard library items via **`::core::...`** (prefer `::core` over `::std` so `no_std` callers work), never bare `crate::...` or unqualified `Option`/`Result` (which callers may shadow).

---

## 2. Fragment Specifier Opacity (Why Forwarded Metavariables Fail to Match)

- **Exact Rule**: Once `macro_rules!` matches input as a parsed AST fragment (`:expr`, `:ty`, `:path`, `:pat`, `:stmt`, `:block`, `:item`, `:meta`), the metavariable becomes an **opaque single AST node**. When forwarded to another macro rule, it can **no longer be destructured into individual tokens**—only `:tt`, `:ident`, and `:lifetime` remain transparent for token-level matching!
- **No lookahead & follow-set rules**: `macro_rules!` parses strictly left-to-right with zero lookahead, and AST fragments restrict what tokens may immediately follow them (e.g., `$e:expr` can only be followed by `=>`, `,`, or `;`—putting an arbitrary identifier or `+` after `$e:expr` is a compile error).

```rust
macro_rules! inner {
    (1 + 2) => { "matched tokens" };
    ($e:expr) => { "opaque expr" };
}

macro_rules! forward_expr { ($e:expr) => { inner!($e) }; }
macro_rules! forward_tt   { ($($t:tt)*) => { inner!($($t)*) }; }

fn opacity_demo() {
    // Forwarded as `:expr` -> opaque AST node, CANNOT match `(1 + 2)`!
    assert_eq!(forward_expr!(1 + 2), "opaque expr");
    // Forwarded as `:tt` -> transparent tokens, matches `(1 + 2)`.
    assert_eq!(forward_tt!(1 + 2), "matched tokens");
}
```

- **Decision Rule**: Keep intermediate helper/forwarding macro rules typed as `$($t:tt)*` until the final rule that actually needs parsed `:expr`/`:ty`/`:pat` semantics.

---

## 3. `#[derive(...)]` Mechanical Generic-Bound Trap

- **Exact Rule**: Standard built-in `#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Default)]` macros operate purely on syntax (no type information) and **mechanically add `T: Trait` bounds for every type parameter `T` on the struct/enum**—even when `T` only appears inside `PhantomData<T>`, `*const T`, or `fn(T)`. (Notable exception: `#[derive(Default)]` on a generic enum with a `#[default]` unit variant does *not* require `T: Default` for type parameters used only in other variants.)
- **Common Misjudgment**: Putting `#[derive(Clone)]` on `struct Handle<T>(PhantomData<T>)` and being surprised when `Handle<NonClone>` fails to implement `Clone` (`E0599` / `E0277`).

```rust
use core::marker::PhantomData;

#[derive(Clone)]
struct DerivedHandle<T>(PhantomData<T>); // expands to `impl<T: Clone> Clone for DerivedHandle<T>`!

struct ManualHandle<T>(PhantomData<T>);
impl<T> Clone for ManualHandle<T> {
    fn clone(&self) -> Self { Self(PhantomData) }
}
```

- **Decision Rule**: When a generic type parameter is only a marker (`PhantomData<T>`, raw pointer, function pointer) and should not constrain `Clone`/`Copy`/`Debug`/`PartialEq`/`Default`, write the trait `impl` manually without the unnecessary `T: Trait` bound.

---

## 4. Constant Patterns & `StructuralPartialEq`

- **Exact Rule**: Using a `const` item of a user-defined struct/enum in a `match` pattern requires the type to derive **`#[derive(PartialEq)]`** (emitting structural equality; `Eq` is not separately required by the pattern rule itself) **and** every field value actually present in the constant must recursively satisfy structural equality.
- **Common Misjudgment**: Implementing `PartialEq` manually on a struct (or on an inner field type) and trying to match against `const FOO: MyStruct = ...;` -> fails to compile (`must be annotated with #[derive(PartialEq)]`). Also note: an unqualified lowercase identifier in a `match` arm binds a **new local variable** rather than matching a `const`—use `UPPER_CASE` constants or a qualified path (`Self::FOO`).
- **Decision Rule**: Either `#[derive(PartialEq)]` recursively on all matched fields if structural equality matches the type's semantics, or compare with a match guard (`x if x == FOO => ...`).

---

## 5. Procedural Macro Boundaries (Tokens, Spans & Name Resolution)

- **Pure syntax, zero type information**: Proc macros (derive, attribute, function-like) transform `TokenStream -> TokenStream` **before** name resolution and type checking. They cannot inspect whether a field type implements `Copy`/`Clone`, resolve type aliases, or read another module's items.
- **Span & hygiene**:
  - `Span::call_site()` resolves identifiers in the caller's scope (non-hygienic, can collide with caller names unless fully qualified like `::core::result::Result::Ok`).
  - `Span::mixed_site()` matches `macro_rules!` hygiene for local bindings while still resolving items at the call site.
  - Attaching the offending input token's span to `compile_error!` points compiler diagnostics directly at the user's source location instead of the macro invocation site.
- **Crate boundary**: Proc macros must live in a dedicated `proc-macro = true` crate and cannot export normal runtime types/traits from the same crate (use a companion library crate that re-exports the proc macro).
