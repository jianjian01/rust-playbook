# `unsafe` Hygiene, Attributes, `static mut` & Newly Unsafe Functions

- **Applicability**: FFI (`extern` blocks), low-level linker/ABI attributes, `unsafe fn` bodies, `static mut` access, and process environment mutation (`std::env::set_var` / `remove_var`) in Edition 2024 (`rustc >= 1.85.0`).
- **Key Difference**: Edition 2024 makes hidden safety obligations syntactically explicit—separating **declaration-site** obligations from **call-site** obligations.
- **Official References**:
  - [Unsafe `extern` blocks](https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-extern.html)
  - [Unsafe attributes](https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-attributes.html)
  - [`unsafe_op_in_unsafe_fn` warning](https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-op-in-unsafe-fn.html)
  - [Disallowed references to `static mut`](https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html)
  - [Newly unsafe functions](https://doc.rust-lang.org/edition-guide/rust-2024/newly-unsafe-functions.html)
  - [`std::env::set_var` Safety documentation](https://doc.rust-lang.org/std/env/fn.set_var.html#safety)
  - [`CommandExt::pre_exec` Safety documentation](https://doc.rust-lang.org/std/os/unix/process/trait.CommandExt.html#tymethod.pre_exec)

## Summary of Enforcement Levels & Safety Obligations

| Change | Edition 2024 Enforcement | Cross-Edition MSRV | Who Bears the Safety Obligation |
|---|---|---|---|
| `unsafe extern "ABI" { ... }` | **Compile error** without `unsafe` | `1.82.0` | **Block author** guarantees declared signatures/ABIs match linked symbols. Inside the block: `safe fn`/`safe static` means the block author guarantees every call/read is sound; `unsafe fn` (default) keeps call-site preconditions on the **caller**. |
| `#[unsafe(no_mangle)]`, `#[unsafe(export_name = "...")]`, `#[unsafe(link_section = "...")]` | **Compile error** without `unsafe(...)` | `1.82.0` | **Attribute author** guarantees no symbol collisions, valid ABI/calling convention, and safe linker section placement. |
| `unsafe_op_in_unsafe_fn` | **Warn-by-default lint** (not a hard error) | `1.52.0` (opt-in lint) | **`unsafe fn` caller** upholds documented preconditions; **function body author** justifies each inner `unsafe { ... }` block locally. |
| `static_mut_refs` (`&` / `&mut` to `static mut`) | **Deny-by-default lint** | `&raw const` / `&raw mut` stabilized in `1.82.0` | **Accessor** must avoid creating aliasing Rust references to shared mutable static storage. |
| `std::env::set_var`, `std::env::remove_var` | **Compile error** outside `unsafe { ... }` | Edition 2024 (`1.85.0`) | **Caller** guarantees no concurrent environment access/mutation on platforms where env mutation is not thread-safe. |
| `std::os::unix::process::CommandExt::before_exec` | **Compile error** outside `unsafe { ... }` (also deprecated) | Edition 2024 (`1.85.0`) | **Caller** guarantees the closure only runs async-signal-safe operations between `fork()` and `exec()` (no allocator/mutex deadlocks or UB). |

## 1. `unsafe extern` Blocks

```rust
// Compiles on Edition 2021 (rustc >= 1.82) and Edition 2024 (rustc >= 1.85)
unsafe extern "C" {
    // Block author asserts `sqrt` is sound for all `f64` inputs (NaN for negatives, no UB).
    pub safe fn sqrt(x: f64) -> f64;
    // Callers must still uphold pointer validity invariants inside `unsafe { ... }`.
    pub unsafe fn strlen(s: *const core::ffi::c_char) -> usize;
}
```

- **Decision guide**: Only mark an `extern` item `safe` when **every possible safe Rust input** is sound (for example, C's `abs(INT_MIN)` is UB on signed overflow, so `abs` should remain `unsafe fn`). Keep items `unsafe` when in doubt.

## 2. `unsafe` Attributes

- Replace `#[no_mangle]`, `#[export_name = "..."]`, and `#[link_section = "..."]` with `#[unsafe(no_mangle)]`, `#[unsafe(export_name = "...")]`, and `#[unsafe(link_section = "...")]`.
- Because `#[unsafe(...)]` stabilized in **Rust 1.82.0**, crates on Edition 2021 with MSRV `>= 1.82` can migrate immediately.

## 3. `unsafe_op_in_unsafe_fn`

- In Edition 2024, calling unsafe operations directly in an `unsafe fn` body emits a **warning** by default.
- Wrap only the minimal unsafe operations inside inner `unsafe { ... }` blocks with explicit `// SAFETY:` comments explaining how the caller's preconditions satisfy each operation.

## 4. `static mut` References (`static_mut_refs`)

```rust
use std::sync::atomic::{AtomicU32, Ordering};

// Preferred safe replacement when synchronization is feasible:
static SAFE_COUNTER: AtomicU32 = AtomicU32::new(0);
fn inc_safe() {
    SAFE_COUNTER.fetch_add(1, Ordering::Relaxed);
}

// If `static mut` is unavoidable (e.g., FFI), keep the function `unsafe fn`
// so callers explicitly uphold exclusive-access preconditions.
static mut RAW_COUNTER: u32 = 0;

/// # Safety
/// Caller must ensure no other thread concurrently reads or writes `RAW_COUNTER`
/// and no active Rust references to `RAW_COUNTER` exist.
unsafe fn inc_raw() {
    // SAFETY: Guaranteed by caller's exclusive-access precondition.
    unsafe {
        let ptr = &raw mut RAW_COUNTER;
        *ptr += 1;
    }
}
```

- **Engineering recommendation**: Prefer `AtomicU32`, `Mutex<T>`, or `OnceLock<T>`/`LazyLock<T>` over `static mut` whenever safe synchronization is feasible. Never expose a safe wrapper around `static mut` that relies on callers to avoid concurrent access—doing so is unsound. Use `&raw const` / `&raw mut` (stabilized in `1.82.0`) inside an `unsafe fn` or properly synchronized abstraction only when FFI or low-level layout requires `static mut`.

## 5. `std::env::set_var` & `std::env::remove_var`

- **Platform & safety distinction** (per [`std::env::set_var` Safety](https://doc.rust-lang.org/std/env/fn.set_var.html#safety)):
  - **Windows**: Always sound to call in both single-threaded and multi-threaded programs (the OS synchronizes environment block access), though calling it still requires an `unsafe` block in Edition 2024.
  - **Unix / POSIX & other targets**: Rust's own `std::env` functions synchronize with each other via an internal lock, **but** C libraries and OS APIs (e.g., `getenv`, `localtime_r`, DNS resolution, FFI code) read the process environment directly without Rust's lock. Mutating the environment while any other thread may concurrently access it via such calls is **UB**; in practice, `set_var`/`remove_var` is only sound on Unix when the process is single-threaded (or no other thread can read/write the environment concurrently).
- **Distinguish current-process vs. child-process needs**:
  - **Configuring a child process**: Do **not** mutate the current process environment. Use safe `std::process::Command::env` / `Command::env_remove` / `Command::env_clear`.
  - **Configuring the current process**: Only call `unsafe { std::env::set_var(...) }` when single-threaded execution is guaranteed (e.g., early startup before spawning threads). Note that `cargo test` runs tests in parallel by default—even a separate integration test file runs its `#[test]` functions concurrently unless explicitly run with `--test-threads=1` (or in a single-test binary with no background threads).
## 6. `std::os::unix::process::CommandExt::before_exec`

- **Change**: Marked `unsafe fn` starting in Edition 2024 (previously deprecated but safe to call in Edition 2021).
- **Migration**: Replace `before_exec` with `unsafe { CommandExt::pre_exec(...) }`, **and audit the closure body**:
  - In a multi-threaded process, between `fork()` and `exec()`, only **async-signal-safe** operations are sound.
  - Do **not** blindly wrap an existing `before_exec` closure in `unsafe { ... }` if it allocates memory (`String`/`Vec`/`format!`), acquires locks (`Mutex`, stdio/logging), or calls non-async-signal-safe libc functions—those can deadlock or cause UB in the forked child.
