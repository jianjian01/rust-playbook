# `unsafe` Soundness Contracts & Module Boundaries

Use this guide when writing, wrapping, or auditing `unsafe` blocks, `unsafe fn`, `unsafe trait`, or `unsafe impl Send`/`Sync` in Rust code. For cross-language ABI, `unsafe extern`, unwind across FFI, and native sanitizers, see `ffi-boundary-contracts.md`.

## 1. The Soundness Boundary Is the Module, Not `unsafe {}`

Soundness is **non-local**: any safe function inside the same module **or its child submodules** can mutate private fields (`len`, `ptr`, indices) and break an invariant that an `unsafe {}` block relies on.
- Isolate every safety-critical invariant in a small leaf module with **private fields**.
- Audit **every** safe and unsafe method in that module (and any child submodules) across construct, read, mutate, and `Drop`.

## 2. Adversarial Safe-Caller Checklist (Must Survive All Five)

A safe public API wrapping `unsafe` is **unsound** unless it prevents UB even when a safe caller does any of the following:

| Adversarial Safe Action | Typical Soundness Bug | Required Defense |
|---|---|---|
| **Panics mid-operation** | `len` updated before writing `MaybeUninit`, so `Drop` drops uninitialized memory | Update `len` *after* initialization, or use a `Drop` guard to restore the invariant on unwind |
| **Calls `mem::forget` / leaks** | Relying on `Drop` running to revoke a borrowed pointer or unlock shared memory | Memory safety must still hold if `Drop` **never runs** (leaking is safe in Rust) |
| **Re-enters via closure / `Drop`** | Holding a raw pointer or `&mut` assumption across user callbacks or `T::drop` | Finish mutating internal state before invoking arbitrary user code |
| **Writes bogus safe trait impls** | Trusting `Ord`/`Eq`/`Hash`/`Read`/`Deref`/`Clone` to obey laws for bounds safety | Treat safe trait outputs as untrusted data; only `unsafe trait` may carry safety preconditions |
| **Uses across threads** | `unsafe impl Send`/`Sync` missing `T: Send`/`T: Sync` bounds or wrapping `Cell`/`Rc` | Prove thread-safety for every field and generic bound; never add `unsafe impl` to silence `E0277` |

## 3. Raw Pointers, `PhantomData` & Proof Comments

- **Prefer `&raw const` / `&raw mut`** (Rust 1.82+, works in both Edition 2021 and 2024) over `&x as *const _` when taking pointers to `#[repr(packed)]` fields or avoiding intermediate references that would violate aliasing.
- **`PhantomData` governs variance, drop-check, and auto-traits:**
  - Logically owns/drops `T` -> `PhantomData<T>`
  - Logically borrows `&'a T` -> `PhantomData<&'a T>`; `&'a mut T` -> `PhantomData<&'a mut T>`
  - Opt out of `Send` + `Sync` -> `PhantomData<*const ()>`; opt out of `Sync` only -> `PhantomData<Cell<()>>`
- **Split documentation obligations cleanly:**
  - `# Safety` on `unsafe fn` / `unsafe trait`: exact preconditions the **caller or implementor** must uphold.
  - `// SAFETY:` above every `unsafe {}` / `unsafe impl`: why **this exact site** satisfies every precondition, citing the invariant owner.

## 4. Plausible Wrong Turn: Exposing Invariant Fields or Unchecked Wrappers

Making `len` `pub` (or adding a safe `set_len`) lets safe callers read uninitialized slots in `MaybeUninit`, making the entire type unsound. Keep invariant fields private and advance `len` only *after* writing:

```rust
mod bounded {
    use core::mem::MaybeUninit;

    // Safety invariant: `slots[..len]` are initialized, `len <= N`, and `len <= isize::MAX`.
    pub struct FixedVec<T, const N: usize> {
        slots: [MaybeUninit<T>; N],
        len: usize,
    }

    impl<T, const N: usize> FixedVec<T, N> {
        pub const fn new() -> Self {
            Self { slots: [const { MaybeUninit::uninit() }; N], len: 0 }
        }

        pub fn len(&self) -> usize { self.len }

        pub fn push(&mut self, value: T) -> Result<(), T> {
            if self.len == N || self.len == isize::MAX as usize {
                return Err(value);
            }
            self.slots[self.len].write(value);
            self.len += 1; // Advance only after initialization succeeds
            Ok(())
        }

        /// # Safety
        /// `idx` must be strictly less than `self.len()`.
        pub unsafe fn get_unchecked(&self, idx: usize) -> &T {
            // SAFETY: Caller guarantees `idx < self.len()`, and module invariant guarantees
            // `slots[..self.len]` are initialized.
            unsafe { self.slots[idx].assume_init_ref() }
        }

        pub fn as_slice(&self) -> &[T] {
            let ptr = self.slots.as_ptr().cast::<T>();
            // SAFETY: `ptr` comes from live `[MaybeUninit<T>; N]` (non-null, aligned to `T`),
            // `self.len <= N` (and `<= isize::MAX` even for ZSTs), total byte size fits in
            // `isize::MAX` (bounded by the live array), and `slots[..self.len]` are initialized.
            unsafe { core::slice::from_raw_parts(ptr, self.len) }
        }
    }

    impl<T, const N: usize> Drop for FixedVec<T, N> {
        fn drop(&mut self) {
            // If an element's `Drop` panics, remaining elements leak (safe, never double-dropped).
            for slot in &mut self.slots[..self.len] {
                // SAFETY: Every slot in `..self.len` was initialized and is dropped at most once.
                unsafe { slot.assume_init_drop(); }
            }
        }
    }
}

let mut v = bounded::FixedVec::<String, 2>::new();
assert!(v.push("a".into()).is_ok());
assert!(v.push("b".into()).is_ok());
assert_eq!(v.push("c".into()), Err("c".into()));
assert_eq!(v.as_slice(), ["a", "b"]);
// SAFETY: `0 < v.len()` (2 elements pushed).
assert_eq!(unsafe { v.get_unchecked(0) }, "a");
```

Contrast—calling an `unsafe fn` without an `unsafe` block fails to compile (`E0133`; note: stable `rustdoc` checks compilation failure but does not assert the trailing error code):

```rust,compile_fail,E0133
/// # Safety
/// `p` must be valid for reads of `u8`.
unsafe fn raw_read(p: *const u8) -> u8 {
    // SAFETY: Caller guarantees `p` is valid for reads of `u8`.
    unsafe { *p }
}
let x = 1u8;
let _ = raw_read(&raw const x); // E0133: call to unsafe function is unsafe
```

## 5. Verification Gate (Miri & Blind Spots)

- Run `cargo +nightly miri test -p <pkg> <unsafe-filter>` (if nightly + miri is installed locally; do not install toolchains/components unless requested—record as `Unverified` if absent) covering empty/full boundaries, ZSTs (`()`), panicking `Drop`/`Clone`, `mem::forget`, and multi-threaded runs with varied preemption seeds.
- **Residual blind spot:** Green Miri only means *executed paths and schedules* had no detected UB; it cannot prove soundness for unexecuted branches, untested interleavings, or missing adversarial caller cases. Manual invariant proofs remain mandatory.
