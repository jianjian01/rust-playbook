# FFI Runtime Contracts & Unwinding Boundaries

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when defining or calling foreign functions, handling panics/exceptions across FFI boundaries (`extern "C"` vs. `"C-unwind"`, `catch_unwind`), passing callbacks/opaque handles to C, or determining cross-boundary deallocation ownership.
- **SSOT Links**:
  - Edition 2024 `unsafe extern` and `#[unsafe(no_mangle)]` syntax: [`../edition-2024/unsafe.md`](../edition-2024/unsafe.md)
  - `#[repr(C)]` / `#[repr(transparent)]` / `#[repr(packed)]` layout rules: [`memory-layout-and-ub.md`](./memory-layout-and-ub.md)
  - Full `Box::from_raw` / `Vec::from_raw_parts` allocator & layout invariants: [`initialization-and-ownership-transfer.md`](./initialization-and-ownership-transfer.md)
- **Official References**:
  - [The Rustonomicon: FFI](https://doc.rust-lang.org/nomicon/ffi.html)
  - [The Rustonomicon: Representing Opaque Structs](https://doc.rust-lang.org/nomicon/ffi.html#representing-opaque-structs)
  - [The Rustonomicon: Asynchronous Callbacks](https://doc.rust-lang.org/nomicon/ffi.html#asynchronous-callbacks)
  - [Rust Reference: External Blocks & ABIs (`C-unwind`)](https://doc.rust-lang.org/reference/items/external-blocks.html)
  - [`std::panic::catch_unwind`](https://doc.rust-lang.org/std/panic/fn.catch_unwind.html)
  - [`core::slice::from_raw_parts` Safety](https://doc.rust-lang.org/std/slice/fn.from_raw_parts.html)

---

## 1. `extern "C"` vs. `extern "C-unwind"` Unwinding Rules

- **Exact Rules**:
  - **`extern "C"`** (and other non-`-unwind` ABIs):
    - **Rust `panic!` crossing out of `extern "C"`**: Guaranteed to **abort the process** (no longer UB since Rust 1.81, even under `panic = "unwind"`).
    - **Foreign exception (e.g., C++ `throw`) crossing into Rust through `extern "C"`**: **Immediate Undefined Behavior (UB)**.
  - **`extern "C-unwind"`** (and `"system-unwind"`, etc.):
    - Same calling convention as `"C"`, but permits Rust panics and compatible foreign exceptions (e.g., C++ exceptions on supported platforms) to unwind across the FFI boundary and run destructors cleanly under `panic = "unwind"`. (Under `panic = "abort"`, a compatible foreign exception entering Rust via `"C-unwind"` aborts the process.)
  - **C `longjmp` / thread cancellation**: Jumping across Rust stack frames via `longjmp` skips destructors and is **UB**; `"C-unwind"` does *not* make `longjmp` safe.

---

## 2. `std::panic::catch_unwind` Boundaries

- **Exact Rules**:
  1. `catch_unwind` catches **unwinding** Rust panics only. Under `panic = "abort"` (or double-panic / fatal runtime aborts), `catch_unwind` **cannot** catch the panic—the process aborts.
  2. Its behavior on **foreign exceptions** is unspecified per `std::panic::catch_unwind` docs; do not assume it reliably catches C++ exceptions. It also does **not** suppress the global panic hook.
  3. Use `catch_unwind` at `extern "C"` entry points when a Rust library must return an error code to a C caller instead of aborting the host process.
  4. Only wrap with `AssertUnwindSafe` when the closure actually captures non-`UnwindSafe` state (like `&mut T`) *and* you have verified logical consistency on unwind—do **not** apply `AssertUnwindSafe` blindly.

```rust
use std::panic::catch_unwind;

#[unsafe(no_mangle)]
pub extern "C" fn rust_entry(x: i32) -> i32 {
    // `x: i32` is already `UnwindSafe`; no `AssertUnwindSafe` needed.
    catch_unwind(|| x.checked_mul(2).expect("overflow")).unwrap_or(-1)
}
```

---

## 3. Cross-Boundary Allocation & Deallocation Ownership

- **Exact Rule**: **Whoever allocates must deallocate.** Memory allocated by Rust's global allocator (`Box`, `Vec`, `CString`) must be freed by Rust, and memory allocated by C's `malloc` must be freed by C's `free` (see [`initialization-and-ownership-transfer.md`](./initialization-and-ownership-transfer.md) §4 for full allocator/layout invariants).
- **Safe signature discipline for exported destructors**: If an exported `free_foo(ptr: *mut Foo)` reconstructs `Box::from_raw(ptr)`, mark it **`unsafe extern "C" fn`** with a `# Safety` contract (pointer must be null or previously returned by `new_foo` and not yet freed)—unless the Rust side validates the handle against an internal registry.

```rust
#[unsafe(no_mangle)]
/// # Safety
/// `ptr` must be null or a pointer previously returned by `new_foo` that has not been freed.
pub unsafe extern "C" fn free_foo(ptr: *mut i32) {
    if !ptr.is_null() {
        // SAFETY: Caller guarantees `ptr` came from `Box::into_raw` and is uniquely owned.
        unsafe { drop(Box::from_raw(ptr)); }
    }
}
```

---

## 4. Types, Pointers, Strings & Callbacks Across FFI

- **Use `core::ffi::c_*` types** (`c_int`, `c_long`, `c_char`, `c_void`, etc.) to match C widths rather than assuming `i32`/`usize`.
- **Forbidden direct FFI types**: Never pass Rust `String`, `&str`, `Vec<T>`, `&[T]`, fat pointers (`&dyn Trait`, `Box<dyn Trait>`), or arbitrary `Option<T>` directly across `extern "C"`. Only thin-pointer null-pointer-optimized types with matching C ABI (e.g., `Option<extern "C" fn(...)>`, `Option<NonNull<T>>` where `T: Sized`) match nullable C pointers.
- **`CString::as_ptr()` temporary trap**: `let p = CString::new("hi").unwrap().as_ptr();` creates a **dangling pointer immediately** because the temporary `CString` drops at `;`. Bind the `CString` to a `let` variable that outlives the C call.
- **Opaque C types**: Represent C forward-declared structs with an **inhabited ZST** (`size_of == 0`, distinct from uninhabited `enum Opaque {}`) per the Rustonomicon:
  ```rust
  use core::marker::{PhantomData, PhantomPinned};
  #[repr(C)]
  pub struct OpaqueHandle {
      _data: [u8; 0],
      _marker: PhantomData<(*mut u8, PhantomPinned)>,
  }
  ```
- **Pointer validation from C (`is_null()` is necessary, NOT sufficient)**: Before constructing `&T`, `&mut T`, or `&[T]` from a foreign pointer, you must verify or obtain caller guarantees for **all** of: non-null, proper alignment, live valid allocation, initialized valid `T`, appropriate lifetime, aliasing rules (**C must not write to bytes behind `&T` / `&[T]` for the borrow's duration**—even through an independent C pointer—except inside `UnsafeCell`; `&mut` requires full exclusivity), and for slices (`slice::from_raw_parts`): contiguous single allocation covering the entire range, `len * size_of::<T>() <= isize::MAX`, and no address-space wraparound.
- **Callbacks & asynchronous lifetime contracts**:
  - Pass a stateless `extern "C" fn(ctx: *mut c_void, ...)` trampoline + `ctx` pointer (wrap the Rust body in `catch_unwind` if panics must not abort).
  - For asynchronous/stored callbacks, the `ctx` allocation must remain valid and properly synchronized (`Sync` if invoked from other threads, and guarded against reentrancy) **not only until unregister returns, but until any already-started callback invocation has finished executing**.
