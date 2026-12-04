# Rust 2024 Edition Index

- **Baseline**: Rust 2024 Edition starts at **`rustc 1.85.0`** (`edition = "2024"` in `Cargo.toml`).
- **Comparison discipline**: Always distinguish **Edition** (`2021` vs. `2024`), **actual toolchain** (`rustc --version`), and **declared MSRV** (optional `rust-version` in `Cargo.toml`). Several rules originally introduced in Edition 2024 changed or expanded across later `1.x` releases—check the version matrix in each topic.
- **Official Guide**: [The Rust Edition Guide — Rust 2024](https://doc.rust-lang.org/edition-guide/rust-2024/)

## Topic Routing (By Code Symptom or Symbol)

Read **only** the topic matching the issue at hand. For a full-crate migration audit, use the checklist below.

| Symptom / Symbol / Question | Post-1.85 Boundary | Topic |
|---|---|---|
| `-> impl Trait` borrow errors at callers (`E0505`/`E0597`), `+ use<..>`, RPIT lifetime capture | `1.85` (`use<..>` since `1.82`) | [RPIT Lifetime Capture](./edition-2024/rpit-capture.md) |
| `if let ... else ...` lock guard drop timing, `Mutex::try_lock`, TOCTOU re-locking | `1.85` | [`if let` Temporary Scope](./edition-2024/if-let-scope.md) |
| Block tail expression without `;`, `E0597`/`E0716` vs. block locals, `Drop` order reversal | `1.85` | [Tail Expression Temporary Scope](./edition-2024/tail-expression-scope.md) |
| `if let ... && let ...`, `while let ... && ...`, short-circuit fallbacks | **`>= 1.88.0`** (Edition 2024 only; see also `releases/1.85-1.89.md`) | [`let` Chains](./edition-2024/let-chains.md) |
| `unsafe extern`, `#[unsafe(no_mangle)]`/`export_name`/`link_section`, `unsafe_op_in_unsafe_fn`, `static_mut_refs`, `env::set_var`/`remove_var`, `CommandExt::before_exec` | `1.85` (syntax/raw refs since `1.82`) | [`unsafe` Hygiene & Newly Unsafe Functions](./edition-2024/unsafe.md) |
| Match ergonomics (`mut`/`ref`/`&` under implicit `ref` mode), binding types, `!` fallback & `never_type_fallback_flowing_into_unsafe` | **`1.92`** (lints deny on all editions), **`1.100`** (`!` fallback on all editions) | [Pattern Matching & Never Type Fallback](./edition-2024/patterns-and-inference.md) |
| `macro_rules!` `:expr` vs. `:expr_2021` (`const {}`, `_`), `missing_fragment_specifier`, `gen` keyword, `#""#` guarded strings | **`1.89`** (`missing_fragment_specifier` hard error on all editions) | [Macros, Fragment Specifiers & Reserved Syntax](./edition-2024/macros.md) |
| Prelude `Future`/`IntoFuture` ambiguity, `Box<[T]>::into_iter()` yielding `T` vs. `&T` | `1.85` (trait impl since `1.80`) | [Standard Library: Prelude & `Box<[T]>`](./edition-2024/standard-library.md) |
| `resolver = "3"`, virtual workspace resolver default, workspace `default-features = false` inheritance, underscore manifest keys | **`1.99`** (inherited `default-features = false` overrides instead of error) | [Cargo: Resolver, `default-features` & Keys](./edition-2024/cargo.md) |
| `cargo test --doc` combined binary, `standalone_crate`, nested `include!` relative paths, `rustfmt` `style_edition` | `1.85` | [Rustdoc & Rustfmt](./edition-2024/rustdoc-and-rustfmt.md) |

## Crate-Wide Migration Checklist

1. **Manifest & Workspace (`cargo.md`)**: Update underscore keys, verify `resolver = "3"` (especially in virtual workspaces), and audit workspace-inherited `default-features = false` against your supported `rustc` range.
2. **Automated Prep**: Run `cargo fix --edition` on Edition 2021 with `rustc >= 1.85.0` across all supported feature and target combinations before flipping `edition = "2024"`. Review any automatic `if let` -> `match` rewrites produced by `cargo fix`, because they preserve the old Edition 2021 lock/drop timing rather than adopting Edition 2024's shorter scope.
3. **Public API Audit (`rpit-capture.md`, `standard-library.md`)**: Check every `pub fn ... -> impl Trait` for unintended lifetime capture (`+ use<..>`), prelude `Future`/`IntoFuture` collisions, and `Box<[T]>::into_iter()` call sites.
4. **Drop & Concurrency Audit (`if-let-scope.md`, `tail-expression-scope.md`)**: Review `if let ... else` locking patterns for TOCTOU windows and blocks with `Drop`-bearing temporaries in tail expressions.
5. **Safety & FFI Audit (`unsafe.md`)**: Migrate `unsafe extern`, `#[unsafe(...)]` attributes, `static_mut_refs`, inner `unsafe {}` blocks in `unsafe fn`, `std::env::set_var`/`remove_var` (prefer `Command::env` for child processes), and `CommandExt::before_exec` (migrate to `pre_exec` and audit for async-signal-safety).
6. **Macros & Patterns (`macros.md`, `patterns-and-inference.md`)**: Audit exported `macro_rules!` using `:expr`, fix `missing_fragment_specifier`, resolve match-ergonomics and `!` fallback errors, and escape `gen` as `r#gen`.
7. **Docs & Formatting (`rustdoc-and-rustfmt.md`)**: Run `cargo test --doc` (check line-sensitive tests and nested `include!` paths) and decide whether to pin `style_edition = "2021"` in `rustfmt.toml` during migration.
8. **MSRV Check (`let-chains.md`)**: Do not adopt `let` chains unless the project targets `rustc >= 1.88.0`.
