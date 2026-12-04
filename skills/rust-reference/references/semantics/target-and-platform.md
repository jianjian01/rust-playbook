# Conditional Compilation, Target Architecture & `no_std` Boundaries

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when choosing between `#[cfg(...)]` and `if cfg!(...)`, writing portable code across pointer widths/endianness/atomic widths, enabling CPU target features safely, or structuring `no_std` / `alloc` crates.
- **SSOT Link**: `#[target_feature]` on safe `fn` (1.86.0) and safe target-feature intrinsics (1.87.0): [`../releases/1.85-1.89.md`](../releases/1.85-1.89.md); `cfg_select!` (1.95.0): [`../releases/1.95-1.99.md`](../releases/1.95-1.99.md).
- **Official References**:
  - [Rust Reference: Conditional Compilation (`#[cfg]` & `cfg!`)](https://doc.rust-lang.org/reference/conditional-compilation.html)
  - [Rust Reference: Code Generation Attributes (`#[target_feature]`)](https://doc.rust-lang.org/reference/attributes/codegen.html#the-target_feature-attribute)
  - [Rust Reference: Preludes & `#![no_std]`](https://doc.rust-lang.org/reference/names/preludes.html#the-no_std-attribute)

---

## 1. `#[cfg(...)]` vs. `if cfg!(...)` (Compile-Time Stripping vs. Type-Checking Both Branches)

- **Exact Rule**:
  - **`#[cfg(pred)]`** strips the annotated item/statement/expression **before name resolution and type checking** when `pred` is false. Platform-specific imports and APIs (e.g. `std::os::unix::...`) only need to exist when `pred` is true.
  - **`if cfg!(pred)`** evaluates `cfg!(pred)` to a `bool` constant (`true` or `false`), **but BOTH branches are still fully name-resolved and type-checked on every target**!
- **High-Frequency AI Mistake**: Writing `if cfg!(unix) { use std::os::unix::...; }` and breaking Windows builds because the `unix` module does not exist on Windows.
- **Decision Rule**: Use `#[cfg(...)]` (or `cfg_select!` on `rustc >= 1.95`) whenever branches reference platform-specific modules/types/APIs. Use `if cfg!(...)` only when both branches compile on all targets and you want dead-code/type checking across platforms.

---

## 2. Target Pointer Width, Endianness & Atomic Availability

- **`usize` / `isize` width**: Determined by `target_pointer_width` (`"16"`, `"32"`, `"64"`). Do **not** assume `usize == u64` (`usize::try_from(u64_val)` can fail on 32-bit targets like `wasm32` or ARMv7).
- **Endianness (`target_endian`)**: Never transmute or cast `&[u8]` directly to `&[u32]` for wire/file formats; use explicit `from_le_bytes` / `from_be_bytes` / `to_ne_bytes`.
- **Atomic width availability (`target_has_atomic`)**: Not all targets support `AtomicU64` (e.g., many 32-bit embedded targets only have `target_has_atomic = "32"` or `"ptr"`). Guard 64-bit atomics with `#[cfg(target_has_atomic = "64")]` in portable `no_std` crates.

---

## 3. Compile-Time vs. Runtime CPU Feature Enablement

- **`-C target-feature=+avx2` / `#[cfg(target_feature = "avx2")]`**: Assumes **every** machine running the compiled binary supports `avx2`. Running that binary on a CPU without `avx2` executes illegal instructions (**UB / `SIGILL`**).
- **Function-level `#[target_feature(enable = "avx2")]` + runtime detection**: Compiles only that function with `avx2` while keeping the binary portable. Callers without `avx2` statically enabled **must** gate the `unsafe` call with runtime detection (e.g., `if std::arch::is_x86_feature_detected!("avx2") { unsafe { fast_path(...) } }`).

---

## 4. `no_std`, `core`, `alloc` & Linking Boundaries

- **Crate hierarchy**:
  - `core`: Always available; no heap allocator, no OS threads/files/I/O. `#![no_std]` switches the prelude from `std` to `core`.
  - `alloc`: Opt-in via `extern crate alloc;` in a `#![no_std]` crate; provides `Box`, `Vec`, `String`, `Arc`, `BTreeMap`, etc., and requires the final binary to supply a **`#[global_allocator]`**.
  - Final `#![no_std]` **binary** (not library!): Must supply a **`#[panic_handler]`** (and `#![no_main]` if no C/OS runtime entry point is used). Never put `#[panic_handler]` or `#[global_allocator]` in a reusable `#![no_std]` **library** crate, or downstream crates will hit duplicate-item link errors.
- **Dual `std` / `no_std` library pattern**: `#![cfg_attr(not(feature = "std"), no_std)]` keeps `std` additive as a Cargo feature.
