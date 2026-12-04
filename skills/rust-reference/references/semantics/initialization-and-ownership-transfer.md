# Initialization, Partial Init & Ownership Transfer Contracts

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`; newer API notes are marked inline). Use when constructing values with `MaybeUninit<T>`, writing/reading raw pointers (`ptr::write`/`read`/`drop_in_place`), resizing buffers via `Vec::set_len`, or transferring heap ownership via `Vec::from_raw_parts`, `Box::from_raw`, or `ManuallyDrop`.
- **Safe alternatives first**: For ordinary array or vector construction, prefer safe `core::array::from_fn`, `Vec::push`, or `Box::new`—they handle partial-init panic cleanup automatically without `unsafe`.
- **SSOT Link**: Static layout, alignment, niche, and validity invariants live in [`memory-layout-and-ub.md`](./memory-layout-and-ub.md). This topic covers the **dynamic step-by-step invariants** during construction and ownership handoff.
- **Official References**:
  - [`core::mem::MaybeUninit`](https://doc.rust-lang.org/core/mem/union.MaybeUninit.html)
  - [`std::vec::Vec::from_raw_parts`](https://doc.rust-lang.org/std/vec/struct.Vec.html#method.from_raw_parts)
  - [`std::vec::Vec::set_len`](https://doc.rust-lang.org/std/vec/struct.Vec.html#method.set_len)
  - [`std::boxed::Box::from_raw`](https://doc.rust-lang.org/std/boxed/struct.Box.html#method.from_raw)
  - [`core::ptr::read` & Ownership](https://doc.rust-lang.org/core/ptr/fn.read.html#ownership-of-the-returned-value)

---

## 1. `MaybeUninit<T>` Partial Initialization & Panic Safety

- **Exact Rules**:
  1. `MaybeUninit<T>` does **not** run `T::drop` when dropped. If initialization panics halfway through an array/buffer, already-initialized elements **leak** unless a drop guard tracks the initialized count and calls `assume_init_drop()` / `ptr::drop_in_place` on `0..initialized`.
  2. Never assign `*slot.as_mut_ptr() = val;` on uninitialized memory—plain assignment **drops the old (uninitialized) value**, causing immediate UB. Always use `slot.write(val)` or `ptr::write(ptr, val)`.
  3. **Field-by-field struct initialization**: Never create `&mut Struct` or `&mut (*ptr).field` to uninitialized memory; use raw projection `&raw mut (*ptr).field` (or `addr_of_mut!((*ptr).field)`) with `ptr::write` and track initialized fields for panic cleanup.
  4. Calling `assume_init()` before **every** field/element is validly initialized is immediate UB.

```rust
use std::mem::MaybeUninit;
use std::ptr;

fn init_array_panic_safe<T, const N: usize>(mut make: impl FnMut(usize) -> T) -> [T; N] {
    struct Guard<T, const N: usize> {
        buf: [MaybeUninit<T>; N],
        init: usize,
    }
    impl<T, const N: usize> Drop for Guard<T, N> {
        fn drop(&mut self) {
            // SAFETY: Only indices `0..self.init` were initialized via `write`.
            for slot in &mut self.buf[..self.init] {
                unsafe { slot.assume_init_drop() };
            }
        }
    }

    let mut guard = Guard {
        buf: [const { MaybeUninit::uninit() }; N],
        init: 0,
    };
    for i in 0..N {
        guard.buf[i].write(make(i));
        guard.init += 1;
    }

    // All N elements are initialized; disarm guard by setting init = 0 and reading out.
    guard.init = 0;
    // SAFETY: Every element in `guard.buf` is initialized; `guard` will drop 0 elements.
    unsafe { ptr::read(&guard.buf as *const [MaybeUninit<T>; N] as *const [T; N]) }
}
```

---

## 2. `ptr::write`, `ptr::read` & `ptr::drop_in_place`

- **`ptr::write(dst, val)`**: Moves `val` into `dst` **without dropping** previous contents of `dst`. Use for uninitialized destinations (writing over an already-initialized value leaks the old value unless dropped first).
- **`ptr::read(src)`**: Performs a bitwise copy of `*src` and transfers ownership of the returned `T`. **Core contract**: For non-`Copy` `T`, after `ptr::read(src)`, the original location **must never be used or dropped again** (otherwise both copies run `Drop`, risking double-free or other UB). Wrapping the original in `ManuallyDrop` or `MaybeUninit` is a common way to uphold this contract.
- **`ptr::drop_in_place(ptr)`**: Runs `T`'s destructor in place without freeing backing memory. Afterward, treat the memory as uninitialized (never drop a second time).

---

## 3. `Vec::set_len` Preconditions

- **Exact Rule**: Calling `unsafe { vec.set_len(new_len) }` requires:
  1. `new_len <= vec.capacity()`.
  2. All elements in `old_len..new_len` are **already validly initialized** (when growing).
- **Shrinking caveat**: `set_len(smaller)` does **not** drop elements in `smaller..old_len`—they leak unless explicitly dropped. To shrink a `Vec` *and* run destructors on the tail, call **`vec.truncate(smaller)` directly on the original length** (do *not* call `set_len(smaller)` first, or `truncate` becomes a no-op and leaks the tail!).
- **Panic-safety ordering**: Never raise `set_len` *before* writing elements into `spare_capacity_mut()`, or a panic during initialization will drop uninitialized slots (UB).

---

## 4. `Vec::from_raw_parts` & `Box::from_raw` Ownership Contracts

- **All Required Invariants for `Vec::from_raw_parts(ptr, len, cap)`**:
  1. **Length bound**: `len <= cap`.
  2. **Initialized prefix**: Elements `0..len` are validly initialized values of type `T`.
  3. **Allocator match**: For non-ZST `T` with `cap > 0`, `ptr` was allocated by **the same global allocator** (`std::alloc::Global` / `Vec::into_raw_parts`). Passing a C `malloc` pointer or a pointer from another allocator/DLL is UB.
  4. **Exact layout match**: `T` has the **exact same alignment** as the original allocation, and `size_of::<T>() * cap` equals the **exact byte size** originally allocated.
  5. **Size bound**: `size_of::<T>() * cap <= isize::MAX`.
  6. **ZST / zero-capacity rule**: If `size_of::<T>() == 0` or `cap == 0`, `ptr` is still **non-null and aligned** (`NonNull::dangling().as_ptr()`).
  7. **Exclusive ownership transfer**: Nothing else accesses or frees `ptr` afterward (except via the returned `Vec`).
- **Related containers**:
  - **`Box::from_raw(ptr)`**: Same allocator, exact layout (including DST metadata for unsized `T`), and exclusive-ownership rules apply. Use `Box::into_raw` (available on all 1.85+ toolchains) or `Box::into_non_null` (stabilized in **Rust 1.99.0**) when ownership will later be reclaimed; starting in Rust 1.99, docs discourage "unleaking" `Box::leak` pointers back into `Box::from_raw` (see [`../releases/1.95-1.99.md`](../releases/1.95-1.99.md)).
  - **`String::from_raw_parts`**: All `Vec<u8>::from_raw_parts` invariants **plus** `0..len` must be valid UTF-8.
- **Safer handoff**: Prefer `Vec::into_raw_parts` (stabilized in Rust 1.93; see [`../releases/1.90-1.94.md`](../releases/1.90-1.94.md)) or `ManuallyDrop::new(vec)` so the original `Vec` cannot double-free.
