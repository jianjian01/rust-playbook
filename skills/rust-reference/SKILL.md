---
name: rust-reference
description: Verify factual Rust language semantics, Rust 2024 Edition (1.85+) changes, per-release feature stabilization and MSRV requirements, and subtle semantic edge cases (evaluation/Drop order, borrowing/NLL/variance, trait resolution/RPIT/dyn, memory layout/aliasing/UB, atomics/memory ordering, async/Pin, const evaluation, macro hygiene/patterns). Use when checking exact Rust version compatibility, resolving subtle semantic or soundness questions, or when a language fact directly changes the implementation choice. Do not use for routine syntax, general refactoring trade-offs, or high-level API design.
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

> Single source of truth: Edition 2021 -> 2024 migration deltas live in **Section A** (`references/edition-2024/`). Section B covers deep invariant semantics under the Rust 2024 baseline without duplicating migration matrices.

| Question / Signal | Reference File |
|---|---|
| Expression evaluation order (including compound assignment), temporary lifetime extension whitelist, struct/tuple/array `Drop` order, `dropck`, `ManuallyDrop` / `mem::forget` / leak amplification | `references/evaluation-and-drop.md` |
| Borrow checker / NLL limits, two-phase borrows, reborrowing, disjoint closure capture, subtyping & variance (`PhantomData`), lifetime elision & default trait object lifetimes | `references/borrowing-and-lifetimes.md` |
| Coherence / orphan rules, method resolution (auto-ref/auto-deref), `dyn` compatibility & trait upcasting, HRTB (`for<'a>`), implied bounds, DST / `?Sized` | `references/types-and-traits.md` |
| `#[repr(...)]` (`C`/`transparent`/`packed`), niche optimization, ZST pointers, aliasing & strict provenance, validity invariants (`MaybeUninit`, immediate UB), `unsafe impl Send/Sync` | `references/memory-layout-and-unsafe.md` |
| Atomic `Ordering` (`Relaxed`/`Acquire`/`Release`/`AcqRel`/`SeqCst`), fences, `UnsafeCell` semantics, `Mutex` poisoning, `RwLock` reentrancy/starvation, `Condvar` spurious wakeups, `OnceLock`/`LazyLock` | `references/concurrency-and-atomics.md` |
| `async` state-machine capture, `Send` inference across `.await`, `Pin<P>` / `Unpin` & structural pinning, `Future::poll` / `Waker` / cancellation-as-drop, `async fn in trait` boundaries | `references/async-and-pin.md` |
| `const` vs. `static` (interior mutability trap), `const fn` & inline `const {}`, const promotion rules, const generics limits | `references/const-and-compile-time.md` |
| `macro_rules!` hygiene & `$crate`, fragment specifier opacity (`:tt` vs. AST fragments), match guards / `#[non_exhaustive]` / `StructuralPartialEq`, `#[derive]` generic-bound traps | `references/macros-and-patterns.md` |

## 3. Fact-Checking Protocol

- **Never guess stabilization versions or Edition behavior.** If a version fact is not covered in the loaded references and cannot be verified against the local toolchain (`rustc --version` / `cargo check`), state clearly that it is unverified rather than inventing a version number.
- **Always connect facts to the project's MSRV & Edition**:
  - If the feature is available under the project's MSRV/Edition, recommend it directly.
  - If the project's MSRV is older, provide the cleanest equivalent fallback pattern.
- **Separate facts from style**: Keep this layer strictly factual (what the language/compiler actually does). If the question turns into a design trade-off or refactoring choice, defer to `rust-refactoring` or `rust-design-guidelines`.
