# FFI, ABI & `cdylib` Boundary Contracts

Use this guide when declaring `extern` blocks, exporting `#[unsafe(no_mangle)]` / `cdylib` symbols, wrapping C libraries (`*-sys`), registering FFI callbacks, or sharing state across DLL boundaries. For pure-Rust `unsafe` invariants, see `unsafe-soundness-contracts.md`.

## 1. Three-Layer Separation & ABI-Safe Types

Keep FFI responsibilities strictly layered:
- **`*-sys` crate**: Raw bindings and link configuration only; no domain logic.
- **Safe wrapper crate**: Owns invariants, RAII drop/close handles, and error translation.
- **`cdylib` / C-API shim**: Thin `extern "C"` boundary converting raw pointers, lengths, and panics into C status codes.

| Allowed Across C FFI | Forbidden Directly Across C FFI |
|---|---|
| `core::ffi::*` (`c_int`, `c_char`, `c_void`), fixed-width integers | `#[repr(Rust)]` structs/enums (unspecified layout) |
| Thin pointers `*const T` / `*mut T` (`T: Sized` or opaque handle), `#[repr(C)]` with FFI-safe fields, `#[repr(transparent)]` wrapping an FFI-safe field | Fat pointers (`*const [T]`, `&[T]`, `&str`), `String`, `Vec<T>`, `#[repr(C)]` containing Rust-only types |
| `extern "C" fn(...)`, `Option<extern "C" fn(...)>` | `dyn Trait`, general `Option<T>` / `Result<T, E>` |

## 2. Edition 2024 Audit Obligations, Unwind & Lifecycle Rules

- **Edition 2024 `unsafe extern` & `unsafe` attrs (`#[unsafe(no_mangle)]`, `#[unsafe(export_name = "...")]`, `#[unsafe(link_section = "...")]`)**: Satisfying syntax via `cargo fix` is **not** an audit. Document who verified: (a) symbol name, signature, and ABI match the linked header/binary; (b) any `safe fn` inside `unsafe extern` is sound for *every* safe Rust call; (c) exported symbol names do not collide globally.
- **Pointer-to-reference checklist**: Before turning `*const T` / `*mut T` from FFI into `&T` / `&mut T` or `&[T]`, validate non-null, alignment, `len.checked_mul(size_of::<T>()).is_some_and(|n| n <= isize::MAX as usize)` (avoiding overflow in the check itself), single live allocation, no address wraparound, initialized memory, and Rust aliasing rules (no overlap with `&mut` targets; immutable while `&T` lives).
- **Allocator pairing**: Memory allocated by Rust (`Box::into_raw`) must be freed only by an exported destructor in the **same Rust library instance** (`Box::from_raw`); C-allocated memory must be freed by C. Never mix allocators.
- **Callback quiescence**: Before dropping or freeing Rust context passed as `*mut c_void` to a foreign callback, prove the foreign side has **unregistered and finished all in-flight invocations**.
- **Unwind & `catch_unwind`**: Under `panic=unwind`, wrap exported `extern "C"` entry points in `std::panic::catch_unwind` to convert Rust panics into error codes—noting that `panic=abort` still aborts, panic hooks still run, dropping a panic payload can double-panic, and foreign C++ exceptions or `longjmp` across `extern "C"` are **UB**. Use `"C-unwind"` on both sides only when cross-language unwinding is an explicit ABI contract.
- **DLL / `cdylib` boundary**: Never assume identical `repr(Rust)` layouts, allocators, `static`/TLS instances, or `TypeId` values across separately compiled shared libraries.

## 3. Plausible Wrong Turn: Overlapping Aliasing or Incomplete `# Safety` Contracts

An exported `extern "C"` function must explicitly define rejectable inputs (null, oversized `len`) as status codes, forbid aliasing between `h` and `ptr`, read input bytes *before* forming `&mut Handle`, and require exclusive quiescence on free:

```rust
use core::ffi::c_int;
use std::panic::{AssertUnwindSafe, catch_unwind};

#[repr(C)]
pub struct Handle {
    total: u64,
}

#[unsafe(no_mangle)]
pub extern "C" fn handle_new() -> *mut Handle {
    Box::into_raw(Box::new(Handle { total: 0 }))
}

/// Returns `0` on success, `-1` on null/oversized input, `-2` on caught Rust panic.
///
/// # Safety
/// - If `h` is non-null, it must be an active pointer returned by `handle_new` from this library
///   instance, with exclusive access for the duration of the call.
/// - If `len > 0 && len <= isize::MAX as usize` and `ptr` is non-null, `ptr` must point to `len`
///   initialized bytes within a single live allocation, without address wraparound, immutable for
///   the duration of the call, and **non-overlapping** with `*h`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn handle_add_bytes(h: *mut Handle, ptr: *const u8, len: usize) -> c_int {
    if h.is_null() || len > isize::MAX as usize || (len > 0 && ptr.is_null()) {
        return -1;
    }
    let res = catch_unwind(AssertUnwindSafe(|| {
        // Read input before creating `&mut *h` to minimize aliasing window.
        let delta: u64 = if len == 0 {
            0
        } else {
            // SAFETY: `len` is in `1..=isize::MAX`, `ptr` is non-null, and caller guarantees
            // `len` initialized, immutable, non-wrapping bytes in one live allocation.
            let bytes = unsafe { core::slice::from_raw_parts(ptr, len) };
            bytes.iter().map(|&b| u64::from(b)).sum()
        };
        // SAFETY: `h` is non-null, exclusive, non-overlapping with `ptr`, and live.
        let handle = unsafe { &mut *h };
        handle.total = handle.total.wrapping_add(delta);
        0
    }));
    res.unwrap_or(-2)
}

/// # Safety
/// `h` must be null or an exclusive, quiescent pointer returned by `handle_new` from this library
/// instance—no concurrent/in-flight calls, references, or callbacks may use `h`—freed at most once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn handle_free(h: *mut Handle) {
    if !h.is_null() {
        // SAFETY: Exclusive quiescent ownership returns to the matching Rust allocator.
        unsafe { drop(Box::from_raw(h)); }
    }
}

let h = handle_new();
let data = [10u8, 20, 12];
// SAFETY: `h` is live and exclusive, `data` is distinct/initialized, and `h` is freed once.
unsafe {
    assert_eq!(handle_add_bytes(h, core::ptr::null(), 0), 0);
    assert_eq!(handle_add_bytes(h, core::ptr::null(), 1), -1);
    assert_eq!(handle_add_bytes(h, data.as_ptr(), usize::MAX), -1);
    assert_eq!(handle_add_bytes(h, data.as_ptr(), data.len()), 0);
    assert_eq!((*h).total, 42);
    handle_free(h);
}
```

## 4. Verification Gate

- Pin ABI layouts with `core::mem::size_of`, `align_of`, and `core::mem::offset_of!` tests matching the C header.
- Run a **bidirectional native C test harness** linking the exported symbols under **ASan / TSan / UBSan** (note: run ASan and TSan separately; C harness sanitizers do not automatically instrument Rust code unless built with sanitizer flags).
- **Residual blind spot:** Standard Miri runs cannot inspect foreign C implementations (use Miri for pure-Rust wrapper logic and native sanitizers + manual ABI review for the FFI boundary).
