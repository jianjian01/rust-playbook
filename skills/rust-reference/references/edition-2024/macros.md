# Macros, Fragment Specifiers & Reserved Syntax

- **Applicability**: Declarative macros (`macro_rules!`) using `:expr` or omitting fragment specifiers, identifiers named `gen`, and `#` adjacent to string literals.
- **Key Differences**:
  1. `:expr` in Edition 2024 matches `const { ... }` blocks and `_` expressions; use `:expr_2021` for the previous grammar.
  2. `missing_fragment_specifier` is a hard error in Edition 2024 (`rustc 1.85+`) and across **all editions starting in `rustc 1.89.0`**.
  3. `gen` is a reserved keyword and `#""#` / `##` are reserved guarded-string tokens.
- **Official References**:
  - [Rust Edition Guide: Macro fragment specifiers](https://doc.rust-lang.org/edition-guide/rust-2024/macro-fragment-specifiers.html)
  - [Rust Edition Guide: Missing macro fragment specifiers](https://doc.rust-lang.org/edition-guide/rust-2024/missing-macro-fragment-specifiers.html)
  - [Rust Edition Guide: `gen` keyword](https://doc.rust-lang.org/edition-guide/rust-2024/gen-keyword.html)
  - [Rust Edition Guide: Reserved syntax](https://doc.rust-lang.org/edition-guide/rust-2024/reserved-syntax.html)

## 1. `:expr` vs. `:expr_2021` (Definition-Site Edition Matters)

- **Classification**: **Macro expansion behavior change** (can silently select a different macro arm without a compile error).
- **Critical rule**: Which grammar `:expr` uses is determined by the **edition of the crate where the macro is defined**, *not* the edition of the caller.
- **What `:expr` newly matches in Edition 2024**: **top-level** inline `const { ... }` blocks and `_` (underscore expressions). (Nested `const {}` / `_` inside larger expressions were already matched by `:expr`.)

### Minimal Comparison (Same Input, Different Arm Matched)

```rust
macro_rules! classify {
    ($e:expr) => { "expr" };
    (_) => { "underscore" };
    (const $b:block) => { "const_block" };
}

fn check() {
    let a = classify!(_);
    let b = classify!(const { 1 });
    // Defined in Edition 2021: a == "underscore", b == "const_block"
    // Defined in Edition 2024: a == "expr",       b == "expr"
    let _ = (a, b);
}
```

- **Macro defined in Edition 2021**: `classify!(_)` expands to `"underscore"` and `classify!(const { 1 })` expands to `"const_block"`.
- **Macro defined in Edition 2024**: Both inputs match the first `$e:expr` arm and expand to `"expr"`.
- **Preserving 2021 arm dispatch in Edition 2024**: Replace `$e:expr` with `$e:expr_2021` (or move the specific `_` / `const $b:block` arms *above* the `$e:expr` arm if you only need priority).

## 2. Missing Macro Fragment Specifiers (`missing_fragment_specifier`)

- **Classification**: **Hard compile error** (even for unused macro arms).

| `rustc` Version | Edition 2021 | Edition 2024 |
|---|---|---|
| `1.85.0` – `1.88.x` | Deny-by-default lint (`#[allow]` still accepted) | **Hard error** |
| `>= 1.89.0` | **Hard error** (expanded to **all editions**) | **Hard error** |

```rust
macro_rules! broken {
    () => {};
    ($x) => {}; // Hard error: missing fragment specifier (e.g. `$x:ident`)
}
```

- **Migration**: Remove the unused malformed arm or add an explicit fragment specifier (`$x:ident`, `$x:expr`, `$x:tt`, etc.).

## 3. Reserved Keyword (`gen`) & Guarded String Syntax

| Token / Pattern | Edition 2021 | Edition 2024 | Migration |
|---|---|---|---|
| `gen` as identifier (`fn gen()`, `let gen = 1;`) | Valid identifier | **Compile error** (reserved keyword) | Rename or escape as raw identifier `r#gen` |
| `#` immediately before string literal (`#"foo"#`, `##`) | Separate `#` + string token | **Compile error** (reserved guarded string syntax) | Insert whitespace (`# "foo"`) in macros/code when `#` is a separate token |

- **Verification**: Compile `classify!` under `--edition 2021` vs. `--edition 2024` on the same `rustc` (`>= 1.85.0`) and assert the returned string branch; compile `let gen = 1;` to confirm keyword reservation in 2024.
