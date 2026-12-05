# Modernizing Rust Idioms Safely (1.85 – 1.100+)

Use this playbook when cleaning up older boilerplate or adopting modern Rust stdlib/language idioms during a bounded refactor. **Never modernize for novelty alone**—run the Do-Nothing Gate and verify the project's **effective `edition`** and **declared MSRV (`rust-version`)** first (if MSRV is omitted/unknown, avoid silently requiring post-1.85 syntax or APIs without noting the minimum `rustc` version). The table below already provides the minimum `rustc`/Edition for each listed idiom—do **not** re-read `rust-reference` release notes unless checking a feature not listed here.

## 1. Signal-to-Modern-Idiom Decision Matrix

| Legacy Code Signal | Modern Replacement | Behavior & Invariants to Preserve | Min Rust / Edition |
|---|---|---|---|
| Manual `split_at_mut` gymnastics or `unsafe` raw pointers to mutate 2+ known indices/keys | `slice::get_disjoint_mut` / `HashMap::get_disjoint_mut` | Bounds and overlap checks; **`HashMap::get_disjoint_mut` panics on duplicate keys**—deduplicate or check equality first if keys come from untrusted input | **1.86** |
| `slice.windows(N)` with manual `w[0]`, `w[1]` indexing or index loops over fixed-width windows | `slice::array_windows::<N>()` (`for [a, b] in xs.array_windows()`) | Empty/short-slice behavior (`xs.len() < N` yields 0 items) and zero-panic destructuring | **1.94** |
| Deeply nested `if let` / `.is_some()` + `.unwrap()` chains; nested `match` inside arms | `let` chains in `if`/`while` (**1.88 + Ed. 2024**) or `match` `if let` guards (**1.95**) | Left-to-right **short-circuit order** (do not eagerly evaluate side-effectful calls) and full fallback arm coverage | **1.88 (Ed. 2024)** / **1.95** |
| `Pin<Box<dyn Future>>` async callbacks or awkward shared-state wrappers for sequential traversal | `async` closures (`async \|x\| ...`) + `AsyncFn` / `AsyncFnMut` / `AsyncFnOnce` | Sequential `.await` ordering and borrow lifetimes; if callers need concurrent tasks, design task ownership and ordering explicitly instead | **1.85** |
| Boilerplate `fn as_supertrait(&self) -> &dyn Super` methods solely to coerce trait objects | Trait object upcasting (`&dyn Sub` -> `&dyn Super`) | `dyn` compatibility and existing vtable/object-safety contracts (do not remove public helper methods on published B2 crates without SemVer review) | **1.86** |
| Duplicated cleanup on every `?` / early return, or small `scopeguard` deps for local rollback | `std::mem::DropGuard` (`DropGuard::new` + `DropGuard::dismiss`) | **Rollback scope is strictly the guarded local state** (e.g., `Vec::truncate`); external I/O, DB writes, or RPCs still need their own transactions/compensation | **1.100** |
| `assert!(matches!(val, Pat))` hiding actual values on failure; stale `#[allow(...)]` | `assert_matches!` / `debug_assert_matches!` (**1.96**) & `#[expect(..., reason = "...")]` (**1.81**) | Assertion side-effect purity (`debug_assert_matches!` is stripped in release builds) and declared MSRV | **1.96** / **1.81** |
| `cfg-if` dependency or chained `#[cfg]`/`#[cfg(not)]`; `RUSTFLAGS="-D warnings"` busting build caches | `cfg_select!` (**1.95**) & Cargo `build.warnings` / `CARGO_BUILD_WARNINGS=deny` (**1.97**) | First-match branch ordering in `cfg_select!`; keep CI warning policy decoupled from `RUSTFLAGS` | **1.95** / **1.97** |
| Per-iteration `i.to_string()` / `format!("{i}")` in hot logging, CSV, or protocol encoders | `NumBuffer` + integer `format_into` (reusing a stack buffer for `&str`) | Exact formatting radix/sign; skip for cold paths where `format!` is clearer | **1.98** |
| Vectorization-blocked float reduction loops in measured hotspots | `f32`/`f64::algebraic_add`, `algebraic_mul`, etc. | **Changes allowed floating-point reassociation and rounding**—use only when numerical tolerance is explicitly permitted and verified with accuracy tests + benchmarks; never use for bit-reproducible math | **1.98** |

## 2. Plausible Wrong Turns

1. **Adopting syntax newer than the project's MSRV**: Rewriting nested `if let` into `let` chains compiles on local `rustc 1.97`, but breaks CI on `rust-version = "1.85.0"` (requires `>= 1.88.0` **and** `edition = "2024"`). Always verify against the declared MSRV toolchain before committing.
2. **Over-promising `DropGuard` rollback**: Wrapping a local `Vec` in `DropGuard` restores the `Vec` on `?`, but does *not* undo HTTP requests or database rows written inside the loop. Confirm what callers expect on partial failure.
3. **Churning working code without an active driver**: Replacing working `windows(2)` or `cfg-if` across untouched modules adds diff noise and risks raising MSRV implicitly. Only modernize code already in scope for a real defect, dependency removal, or measured hotspot.

## 3. Reference Patterns

### A. Sequential Async Callback with `AsyncFnMut` (Rust 1.85+, Edition 2024)

Allows callers to borrow and mutate local state across `.await` without boxing futures or introducing `Arc<Mutex<Vec<_>>>`:

```rust
use std::future::Future;
use std::pin::pin;
use std::task::{Context, Poll, Waker};

async fn visit_all<E>(
    keys: &[&str],
    mut visit: impl AsyncFnMut(&str) -> Result<(), E>,
) -> Result<(), E> {
    for &key in keys {
        visit(key).await?;
    }
    Ok(())
}

async fn collect_upper(keys: &[&str]) -> Result<Vec<String>, &'static str> {
    let mut rows = Vec::with_capacity(keys.len());
    visit_all(keys, async |key| {
        if key.is_empty() {
            return Err("empty key");
        }
        rows.push(key.to_ascii_uppercase());
        Ok(())
    })
    .await?;
    Ok(rows)
}

// Ready-immediately future poll helper (no runtime needed for unit tests)
let mut fut = pin!(collect_upper(&["a", "b"]));
let mut cx = Context::from_waker(Waker::noop());
assert_eq!(
    fut.as_mut().poll(&mut cx),
    Poll::Ready(Ok(vec!["A".to_string(), "B".to_string()]))
);
```

### B. Atomic Local Rollback with `DropGuard` (Requires Rust 1.100+)

Centralizes rollback for every `?` early-return path so partial failure leaves `ids` at its pre-call length (for MSRV `< 1.100`, use a small local `struct Guard` with `impl Drop` or validate-all-before-mutate):

```rust,ignore
// Requires Rust 1.100+ (`std::mem::DropGuard`)
use std::mem::DropGuard;

fn append_resolved<E>(
    ids: &mut Vec<u32>,
    names: &[&str],
    mut resolve: impl FnMut(&str) -> Result<u32, E>,
) -> Result<(), E> {
    let start = ids.len();
    let mut pending = DropGuard::new(ids, |v| v.truncate(start));
    for &name in names {
        pending.push(resolve(name)?);
    }
    DropGuard::dismiss(pending);
    Ok(())
}
```

## 4. Verification Checklist

- **MSRV gate**: Run `cargo check` / `cargo test` on the project's declared `rust-version` toolchain (if declared), not only on the latest local `rustc`. Skip `--release` builds unless verifying a performance idiom below.
- **Behavior gate**: Add or run a targeted test for the preserved invariant (e.g., short-circuiting on `let` chains, duplicate-key handling on `get_disjoint_mut`, pre-call state restoration on `Err` for `DropGuard`).
- **Performance gate**: For `NumBuffer::format_into` or `algebraic_*`, keep the change only if before/after release benchmarks confirm a real win and numerical accuracy tests still pass.
