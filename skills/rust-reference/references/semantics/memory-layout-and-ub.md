# Memory Layout, Alignment, Validity Invariants & Aliasing/Provenance

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`; newer API/feature versions are noted inline). Use when auditing `#[repr(...)]` layouts, `repr(packed)` alignment UB, niche optimization and ZST pointer rules, immediate-UB validity invariants, `transmute`/`zeroed` hazards, or raw-pointer aliasing and strict provenance.
- **SSOT Links**:
  - Edition 2024 `unsafe` syntax/attributes/`static mut`: [`../edition-2024/unsafe.md`](../edition-2024/unsafe.md)
  - Dynamic construction, `MaybeUninit` partial init, `Vec::from_raw_parts`: [`initialization-and-ownership-transfer.md`](./initialization-and-ownership-transfer.md)
- **Official References**:
  - [Rust Reference: Type Layout](https://doc.rust-lang.org/reference/type-layout.html)
  - [Rust Reference: Behavior Considered Undefined](https://doc.rust-lang.org/reference/behavior-considered-undefined.html)
  - [`core::ptr::NonNull`](https://doc.rust-lang.org/core/ptr/struct.NonNull.html)
  - [`core::ptr::read_unaligned`](https://doc.rust-lang.org/core/ptr/fn.read_unaligned.html)
  - [`std::ptr`: Strict Provenance & Safety](https://doc.rust-lang.org/std/ptr/index.html#strict-provenance)
  - [The Rustonomicon: Exotically Sized Types (ZSTs)](https://doc.rust-lang.org/nomicon/exotic-sizes.html)

---

## 1. `#[repr(...)]` Layout Guarantees & `repr(packed)` UB

| Attribute | Layout Guarantee | Key Edge Case |
|---|---|---|
| `#[repr(Rust)]` (default) | **No** guarantee on field order, padding, or size across compilations | Do not treat layout as a stable byte protocol or pass directly across FFI |
| `#[repr(C)]` | C-compatible field order, alignment, and padding | Still contains uninitialized padding bytes—casting to `&[u8]` is UB if padding exists; also does not fix endianness or C integer widths |
| `#[repr(transparent)]` | Identical ABI/layout to its single non-ZST field (or single >1-aligned ZST, or unit if none) | Allowed on structs/single-variant enums with **at most one** non-1-aligned-ZST field + any number of 1-aligned ZST fields |
| `#[repr(u8/i32/...)]` on enum | Fixes discriminant integer representation | Combine `#[repr(C, u8)]` to fix both tag and payload layout for field-bearing enums |
| `#[repr(packed)]` / `#[repr(packed(N))]` | Lowers alignment to `1` (or `min(N, natural_align)`) | **Creating `&s.field` or `&mut s.field` to an under-aligned field is immediate UB—even without reading it (`E0793`)!** |

### `repr(packed)` Safe Access vs. Ownership Trap

```rust
#[repr(packed)]
struct Packed {
    tag: u8,
    value: u32, // alignment is 1, not 4!
}

fn read_packed(p: &Packed) -> u32 {
    // UB (hard error `E0793`: reference to field of packed struct is unaligned):
    // let r: &u32 = &p.value;

    // Sound 1 (for Copy fields): copy by value directly.
    let a = p.value;

    // Sound 2 (for Copy fields via raw pointer): `addr_of!` + `read_unaligned`.
    let b = unsafe { core::ptr::addr_of!(p.value).read_unaligned() };
    assert_eq!(a, b);
    a
}
```

- **Non-`Copy` warning for `read_unaligned`**: `read_unaligned` only solves alignment—like `ptr::read`, it creates a bitwise copy. Calling `read_unaligned` on a non-`Copy` field of a borrowed `&Packed` duplicates ownership and causes **double-drop UB** unless you explicitly take ownership and prevent the original field from ever being used or dropped again (e.g., via `ManuallyDrop` or `mem::forget`).

---

## 2. Niche Optimization & ZST Pointer Rules

### 2.1 Niche Optimization
- **Guaranteed subset**: `size_of::<Option<T>>() == size_of::<T>()` is guaranteed for `&T`, `&mut T`, `fn(...)`, `NonNull<T>`, `NonZero<Int>`, and `Box<T>` (for `Sized` `T`, plus `#[repr(transparent)]` wrappers around them). Do not assume niche layouts for arbitrary `repr(Rust)` types.

### 2.2 Zero-Sized Types (ZSTs): Distinguish References, Slices & Raw Ops
- **References (`&Zst`, `&mut Zst`) and `slice::from_raw_parts(ptr, 0)`**: Always require a **non-null, properly aligned** pointer (even when `len == 0` or `size_of::<T>() == 0`). Passing `ptr::null()` to `slice::from_raw_parts` is **immediate UB**; use `NonNull::dangling().as_ptr()`.
- **Raw `ptr::read` / `ptr::write` of ZSTs**: Conservatively use non-null aligned pointers (`NonNull::dangling()`) for 1.85 portability; newer `std::ptr` docs relax nullability for certain zero-sized raw reads/writes, but never for references or slices.

---

## 3. Validity Invariants (Immediate UB on Construction)

Merely producing a value violating its type's validity invariant is **immediate UB**—even if the value is never read:

- `bool` with any byte other than `0` or `1`; `char` outside `0x0..=0xD7FF` or `0xE000..=0x10FFFF`; `enum` with an invalid discriminant.
- **`&T`, `&mut T`, and `Box<T>`**: Must be **non-null, aligned, non-dangling**, and point to a validly initialized `T`.
- **`NonNull<T>`**: Intrinsic validity invariant is **non-null only**—it *may* safely hold an unaligned or dangling non-null address (alignment and provenance/validity are required only when dereferencing or converting to a reference).
- **Uninitialized memory**: Reading uninitialized bytes (including struct padding) into normal types (even `u8`) is UB; `MaybeUninit<T>`, `union`s, and padding bytes follow dedicated validity rules.
- **Uninhabited types**: Producing `!`, `Infallible`, or `enum Empty {}` (e.g., `unsafe { mem::zeroed::<Infallible>() }`, or `mem::zeroed::<!>()` on `rustc >= 1.100`) is immediate UB.
- **High-Frequency `unsafe` Value Traps**:
  - **`mem::transmute` only checks size equality**, never validity or alignment.
  - **`mem::zeroed()` / `MaybeUninit::zeroed().assume_init()`** is UB for references, `NonNull`, `fn` pointers, `NonZero`, and any enum without a valid 0 discriminant.
  - **`ptr::add` / `ptr::offset`** must stay within the same allocated object (or one byte past the end) and fit in `isize`—out-of-bounds `add`/`offset` is UB **even if never dereferenced** (use `wrapping_add` / `wrapping_offset` for arbitrary arithmetic).

---

## 4. Aliasing & Strict Provenance

- **Reference Aliasing Core Rule**:
  - `&mut T` requires **exclusive** access for its active lifetime (no other pointer may read/write the referent except pointers derived from that `&mut T`).
  - `&T` requires **immutability** for its active lifetime: writing through any pointer derived from `&T` is UB unless the bytes lie inside an `UnsafeCell<U>`.
- **Model Status (Normative vs. Experimental)**: The Rust Reference defines the core aliasing violations above; **Stacked Borrows** and **Tree Borrows** (in Miri) are **experimental mental models**, not finalized language specification. Write `unsafe` code that passes Miri rather than relying on edge cases between them.
- **Strict Provenance (`std::ptr`, stabilized in Rust 1.84.0)**:
  - Prefer `ptr.addr()`, `ptr.with_addr(new_addr)`, and `ptr.map_addr(|a| ...)` over `ptr as usize` / `addr as *const T` casts to preserve provenance.
  - Use `ptr::without_provenance::<T>(addr)` for non-dereferenceable sentinel addresses; never perform non-zero-sized memory accesses through a no-provenance pointer.
  - Use `ptr.expose_provenance()` / `ptr::with_exposed_provenance(addr)` only when round-tripping through an integer API (such as C FFI `uintptr_t`) where no original pointer is available.
