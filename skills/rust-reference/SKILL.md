---
name: rust-reference
description: Verify factual Rust language semantics, Rust 2024 Edition (1.85+) changes, per-release feature stabilization and MSRV requirements, and subtle semantic edge cases (evaluation/Drop/dropck, borrowing/NLL/variance/coercions, traits/GAT/Any/dyn, memory layout/aliasing/UB, MaybeUninit/ownership transfer, FFI/unwinding, atomics/memory ordering, async/Pin, const evaluation, macro hygiene/derive/proc-macros, iterator/collection contracts, numeric overflow/casts/floats, I/O & buffering, UTF-8/OsStr/Path, cfg/target/no_std). Use when checking exact Rust version compatibility, resolving subtle semantic or soundness questions, or when a language fact directly changes the implementation choice. Do not use for routine syntax, general refactoring trade-offs, or high-level API design.
---

# Rust Reference (Layer 1: Facts & Compatibility)

Provide verified Rust facts so implementation choices match the target project's **Edition**, **MSRV**, and exact language semantics.

## 1. Probe Project Constraints First

Before answering version- or edition-sensitive questions, check the target workspace:

1. `Cargo.toml` (and workspace root `Cargo.toml`): `edition`, `rust-version` (MSRV), crate target (`lib` vs. `bin`), and `#![no_std]` indicators.
2. `rust-toolchain.toml` (if present): pinned toolchain channel/version.
3. If neither `rust-version` nor a toolchain file is present, state your assumption explicitly (baseline: **Rust 2024 Edition / 1.85.0**) and avoid silently requiring newer features.

## 2. Route to the Right Reference

Load **only** the reference file(s) relevant to the current question—do not read all references upfront.

### A. Edition & Per-Release Compatibility

| Question / Signal | Reference File |
|---|---|
| Full-crate Rust 2024 Edition migration audit or locating the right Edition 2024 topic | `references/edition-2024.md` (index -> `references/edition-2024/<topic>.md`) |
| Specific Rust 2024 Edition question (go directly to the matching topic instead of reading all) | `references/edition-2024/` (`rpit-capture.md`, `if-let-scope.md`, `tail-expression-scope.md`, `let-chains.md`, `unsafe.md`, `patterns-and-inference.md`, `macros.md`, `standard-library.md`, `cargo.md`, `rustdoc-and-rustfmt.md`) |
| Feature stabilization, MSRV checks, and fallbacks for **Rust 1.85.0 – 1.89.0** | `references/releases/1.85-1.89.md` |
| Feature stabilization, MSRV checks, and fallbacks for **Rust 1.90.0 – 1.94.0** | `references/releases/1.90-1.94.md` |
| Feature stabilization, MSRV checks, and fallbacks for **Rust 1.95.0 – 1.99.0** | `references/releases/1.95-1.99.md` |
| Feature stabilization, MSRV checks, and fallbacks for **Rust 1.100.0+** | `references/releases/1.100-1.104.md` |

### B. Language Semantics & Edge Cases (Rust 2024 Baseline)

> Single source of truth: Edition 2021 -> 2024 migration deltas live in **Section A** (`references/edition-2024/`). Section B covers deep invariant semantics under the Rust 2024 (`1.85.0`) baseline without duplicating migration matrices; individual APIs requiring newer `rustc` versions are annotated inline.

| Question / Signal | Reference File |
|---|---|
| Expression evaluation order (including compound assignment), temporary lifetime extension whitelist, `Drop` order, `dropck`, `ManuallyDrop` / `mem::forget` / leak amplification, `?` propagation & labeled-block early exit | `references/semantics/evaluation-and-drop.md` |
| Borrow checker / NLL conditional-return limits, two-phase borrows, `&mut` reborrowing vs. generic move, disjoint closure capture fallback, subtyping & variance (`PhantomData`), default trait object lifetimes | `references/semantics/borrowing-and-variance.md` |
| Coherence / orphan rules, method resolution (auto-ref/auto-deref), `dyn` compatibility, HRTB (`for<'a>`), implied bounds, GAT required `where` clauses, `Box<dyn Any>::type_id()` trap, custom DST / `?Sized` | `references/semantics/traits-and-dispatch.md` |
| `#[repr(...)]` (`C`/`transparent`/`packed` misaligned ref UB), niche optimization, ZST pointers, validity invariants (immediate UB), aliasing & strict provenance | `references/semantics/memory-layout-and-ub.md` |
| `MaybeUninit` partial initialization & panic cleanup, `ptr::write`/`read`/`drop_in_place`, `Vec::set_len`, `Vec::from_raw_parts` & `Box::from_raw` allocator/layout contracts | `references/semantics/initialization-and-ownership-transfer.md` |
| FFI ABI compatibility, `extern "C"` vs. `"C-unwind"`, `catch_unwind` boundaries, cross-FFI deallocation ownership, C callback lifetimes & opaque types | `references/semantics/ffi-and-unwinding.md` |
| Atomic `Ordering` (`Relaxed`/`Acquire`/`Release`/`AcqRel`/`SeqCst` pitfalls), `atomic::fence`, `UnsafeCell` sole interior-mutability boundary, `RwLock` non-reentrancy & `OnceLock`/`LazyLock` recursive init deadlocks | `references/semantics/atomics-and-memory-model.md` |
| `async` state-machine capture & `Send` inference across `.await`, `Pin<P>` / `Unpin` structural pinning & `Drop::drop(&mut self)`, `Future::poll` / `Waker` / cancellation-as-drop, `async fn in trait` boundaries | `references/semantics/async-and-pin.md` |
| `const` inline duplication (interior mutability trap) vs. `static`, `const fn` & inline `const {}`, const promotion rules, const generics limits | `references/semantics/const-evaluation.md` |
| `macro_rules!` hygiene & `$crate`, fragment specifier opacity (`:tt` vs. AST fragments), `#[derive]` mechanical generic-bound traps (`PhantomData`), constant pattern `StructuralPartialEq` | `references/semantics/macros-and-derive.md` |
| `Iterator::next` resumption & `FusedIterator`, `size_hint`/`ExactSizeIterator` unsafe bounds-check prohibition, lazy-removal iterator (`drain`/`extract_if`) early-drop/`forget` contracts, `Hash`/`Eq`/`Ord` & interior-mutability key traps | `references/semantics/iterators-and-collection-contracts.md` |
| Integer overflow (`overflow-checks`, `MIN / -1` panic), shift masking, `as` truncation/saturation vs. `TryFrom`, signed `%` vs. `rem_euclid`, float `NaN`/`-0.0`/`total_cmp` | `references/semantics/numeric-semantics.md` |
| Short `read`/`write`, `read_exact` unspecified buffer on `Err`, `write_all` partial commits before `Err`, `BufReader::into_inner` data loss, `BufWriter` drop flush ignoring errors, `flush` vs. `sync_all` | `references/semantics/io-and-buffering.md` |
| UTF-8 byte-boundary slicing panics, `char` vs. grapheme clusters, lossy `OsStr`/`Path` conversion irreversibility, `OsStr::as_encoded_bytes`, `Path::join` absolute/Windows prefix replacement | `references/semantics/text-and-paths.md` |
| `#[cfg]` vs. `if cfg!(...)` type-checking differences, `target_pointer_width`/`target_endian`/`target_has_atomic`, compile-time vs. runtime CPU `target_feature`, `no_std` / `core` / `alloc` / `#[panic_handler]` | `references/semantics/target-and-platform.md` |

## 3. Fact-Checking Protocol

- **Never guess stabilization versions or Edition behavior.** If a version fact is not covered in the loaded references and cannot be verified against the local toolchain (`rustc --version` / `cargo check`), state clearly that it is unverified rather than inventing a version number.
- **Always connect facts to the project's MSRV & Edition**:
  - If the feature is available under the project's MSRV/Edition, recommend it directly.
  - If the project's MSRV is older, provide the cleanest equivalent fallback pattern.
- **Separate facts from style**: Keep this layer strictly factual (what the language/compiler actually does). If the question turns into a design trade-off or refactoring choice, defer to `rust-refactoring` or `rust-design-guidelines`.
