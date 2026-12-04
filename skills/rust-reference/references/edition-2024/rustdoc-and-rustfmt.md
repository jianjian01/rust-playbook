# Rustdoc & Rustfmt Changes

- **Applicability**: Crates with doctests (`cargo test --doc`), external Markdown documentation included via `#[doc = include_str!(...)]`, and projects running `cargo fmt` / `rustfmt`.
- **Key Differences**:
  1. `rustdoc` **compiles** compatible doctests into a **single binary** (while still executing each doctest in an **independent process**).
  2. Nested `include!` / `include_str!` / `include_bytes!` inside `#[doc = include_str!(...)]` resolve relative to the **Markdown file**, not the `.rs` source file.
  3. `rustfmt` defaults to `style_edition = "2024"` when `edition = "2024"`.
- **Official References**:
  - [Rust Edition Guide: Rustdoc combined tests](https://doc.rust-lang.org/edition-guide/rust-2024/rustdoc-doctests.html)
  - [Rust Edition Guide: Rustdoc nested `include!` change](https://doc.rust-lang.org/edition-guide/rust-2024/rustdoc-nested-includes.html)
  - [Rust Edition Guide: Rustfmt Style Edition](https://doc.rust-lang.org/edition-guide/rust-2024/rustfmt-style-edition.html)

## 1. Rustdoc Combined Doctests vs. `standalone_crate`

- **Classification**: **Build/test harness behavior change** in Edition 2024 (`rustc >= 1.85.0`).
- **Compiled together, executed separately**:
  - In Edition 2021, each doctest was compiled as its own binary.
  - In Edition 2024, `rustdoc` merges compatible doctests into **one compiled binary** (major speedup for `cargo test --doc`), where each doctest is a separate function invoked in an **independent OS process** so runtime global state remains isolated between tests.
- **Automatically excluded from combining** (no annotation needed):
  - `compile_fail`, `ignore`, `no_run` with incompatible attributes, explicit older/mismatched `edition20XX` tags (note: an explicit `edition2024` tag on an Edition 2024 crate is still eligible to be combined with untagged doctests), or crate-level attributes such as `#![global_allocator]` or `#![no_std]`.
- **When to add `standalone_crate`** (` ```rust,standalone_crate `):
  - The doctest asserts exact source line numbers (`line!()`, `std::panic::Location::caller()`), because combining shifts line offsets inside the merged file.
  - The doctest defines crate-wide symbols, link sections, or static constructors/FFI hooks that collide at **compile/link time** with other doctests in the same binary.
  - The doctest must verify standalone compilation behavior without sharing a crate root with other examples.

```rust
/// ```rust,standalone_crate
/// let loc = std::panic::Location::caller();
/// assert_eq!(loc.line(), 3); // line 1 is rustdoc's generated `fn main() {` wrapper
/// ```
pub fn line_sensitive_doc() {}
```

## 2. Rustdoc Nested `include!` Relative Paths

- **Classification**: **Compile error** (file not found) or **wrong file included** in doctests embedded via `#[doc = include_str!("../README.md")]`.
- **What changed**:
  - **Edition 2021**: An `include_str!("fixture.txt")` inside `README.md` resolved relative to the **Rust file** containing `#[doc = include_str!("../README.md")]` (e.g., `src/lib.rs`).
  - **Edition 2024**: It resolves relative to the **Markdown file** (`README.md`) itself.
- **Migration**: Update relative paths inside included Markdown doctests to be relative to the `.md` file, or anchor paths with `concat!(env!("CARGO_MANIFEST_DIR"), "/path/to/fixture.txt")` for edition-independent resolution.

## 3. Rustfmt Style Edition 2024

- **Classification**: **Formatting change** (whitespace/import ordering diff; no runtime impact).
- **What changed**: `cargo fmt` reads `edition = "2024"` from `Cargo.toml` and defaults to `style_edition = "2024"` automatically (including version-aware sorting such as `x8`, `x16`, `x32`, `x64`, Unicode-aware sorting, and updated expression/chain overflow rules). Invoking standalone `rustfmt` directly does **not** read `Cargo.toml`—pass `--edition 2024` / `--style-edition 2024` or configure `rustfmt.toml`.
- **Migration Decision Guide**:
  - To decouple formatting churn from semantic Edition 2024 migration PRs, temporarily pin `style_edition = "2021"` in `rustfmt.toml`, migrate the edition first, then switch to `style_edition = "2024"` in a dedicated formatting commit.
- **Verification**: Run `cargo test --doc` to catch combined-doctest or nested-`include!` issues, and `cargo fmt --check` to inspect Style Edition 2024 diffs.
