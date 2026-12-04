# Iterator & Collection Contracts

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`; `Vec::extract_if` stabilized in 1.87.0). Use when writing generic iterator consumers (especially with `unsafe`), relying on `size_hint`/`ExactSizeIterator`/`FusedIterator`, dropping/leaking lazy-removal iterators (`drain`/`extract_if`), or implementing `Hash`/`Eq`/`Ord` for collection keys.
- **SSOT Links**:
  - `Vec::extract_if` (1.87.0) and `HashMap`/`HashSet::extract_if` (1.88.0): [`../releases/1.85-1.89.md`](../releases/1.85-1.89.md)
  - Leak Amplification (`Drop` is not a soundness guarantee): [`evaluation-and-drop.md`](./evaluation-and-drop.md) §5
- **Official References**:
  - [`core::iter::Iterator::size_hint`](https://doc.rust-lang.org/std/iter/trait.Iterator.html#method.size_hint)
  - [`core::iter::FusedIterator`](https://doc.rust-lang.org/std/iter/trait.FusedIterator.html)
  - [`core::iter::ExactSizeIterator`](https://doc.rust-lang.org/std/iter/trait.ExactSizeIterator.html)
  - [`std::vec::Vec::drain`](https://doc.rust-lang.org/std/vec/struct.Vec.html#method.drain)
  - [`std::vec::Vec::extract_if`](https://doc.rust-lang.org/std/vec/struct.Vec.html#method.extract_if)
  - [`std::collections::HashMap` (Key Logic-Error Contract)](https://doc.rust-lang.org/std/collections/struct.HashMap.html)

---

## 1. `size_hint()` & `ExactSizeIterator` Are NOT `unsafe` Contracts

- **Exact Rule**: Both `Iterator::size_hint()` and `ExactSizeIterator` are **safe traits**. Any safe Rust type can implement them with a buggy or malicious length (e.g., claiming `size_hint() == (100, Some(100))` while yielding 0 or 200 items).
- **Soundness Red Line**: **Never** use `size_hint()` or `ExactSizeIterator::len()` to omit bounds checks, skip capacity checks, or justify `unsafe { slice.get_unchecked(...) }` / `unsafe { vec.set_len(...) }`! Doing so makes a safe generic function **unsound**.
  - Only `unsafe trait TrustedLen` (nightly-only) provides a soundness-grade length contract—and even `TrustedLen` allows `(usize::MAX, None)` when length exceeds `usize::MAX`, so filling containers must still maintain the initialized prefix incrementally.
- **Common Iterator Semantics**:
  - `ExactSizeIterator::len()` returns the **remaining** elements (not the initial total).
  - Adapters (`map`, `filter`, etc.) are **lazy** and do nothing until consumed.
  - Most consumers/adapters take `self` by value; use `iter.by_ref()` to keep using the iterator afterward.
- **Valid uses**: Pre-allocation hints (`Vec::with_capacity(iter.size_hint().0)` — still capped/guarded against huge hostile hints if untrusted), or safe bounds-checked indexing/pushing.

---

## 2. `Iterator::next()` Resumption & `FusedIterator`

- **Exact Rule**: After `Iterator::next()` returns `None`, a general `Iterator` is **allowed to resume yielding `Some(...)`** on subsequent `next()` calls!
- **When `None` stays `None`**: Only iterators implementing **`FusedIterator`** (or wrapped with `.fuse()`) guarantee that once `None` is returned, all subsequent `next()` calls return `None`.
- **Decision Rule**: In custom combinators or loops that may poll an iterator again after `None`, either require `I: FusedIterator` or call `.fuse()` (note: `.fuse()` is specialized in `std` to have zero overhead on iterators already implementing `FusedIterator`).

---

## 3. Lazy-Removal Iterators (`drain` vs. `extract_if`): Early Drop vs. Leak

Dropping a removal iterator early behaves **differently** depending on the API:

| API | If Dropped Early (Partially Consumed) | If Leaked (`mem::forget`) |
|---|---|---|
| `Vec::drain(range)` | **Entire `range` is removed and dropped** (even unvisited elements in `range`) | Unspecified—even elements **outside `range`** (the tail) may be lost; memory-safe (no UB) |
| `Vec::extract_if(range, pred)` (`>= 1.87`) | **Only already-visited matching elements are removed**; unvisited elements stay in the `Vec` (`pred` is NOT called on them) | Unspecified—may leave the **entire `Vec` logically empty** (len set to 0 upfront); memory-safe |
| `HashMap::extract_if(pred)` (`>= 1.88`) | **Only already-visited matching entries are removed**; unvisited entries remain in the map | Removes entries incrementally as visited; remaining unvisited entries stay in the map (memory-safe) |

```rust
fn drain_vs_extract_if_demo() {
    // `drain` removes the ENTIRE range on drop even if only 1 item was pulled:
    let mut v1 = vec![1, 2, 3, 4];
    {
        let mut d = v1.drain(1..3);
        assert_eq!(d.next(), Some(2));
    } // `3` is ALSO removed and dropped here!
    assert_eq!(v1, [1, 4]);

    // `extract_if` leaves unvisited items intact on early drop:
    let mut v2 = vec![1, 2, 3, 4];
    {
        let mut ex = v2.extract_if(.., |x| *x % 2 == 0);
        assert_eq!(ex.next(), Some(2));
    } // `4` was never visited, so it stays in `v2`!
    assert_eq!(v2, [1, 3, 4]);
}
```

---

## 4. `Hash`, `Eq`, `Ord` Consistency & Interior-Mutability Key Traps

- **Exact Contracts** (for `HashMap`/`HashSet` and `BTreeMap`/`BTreeSet`):
  1. **`Eq` + `Hash` consistency**: `k1 == k2` **must imply** `hash(k1) == hash(k2)` (and likewise for `Borrow<Q>` lookups: `Borrowed::eq` and `Borrowed::hash` must agree with the owned key `K`).
  2. **`Ord` total order**: Must be reflexive, antisymmetric, transitive, and consistent with `PartialOrd` and `Eq`.
  3. **No mutation of key identity while stored**: Modifying a key via interior mutability (`Cell`/`RefCell`/`Mutex`/`Atomic*`) in a way that changes its `Hash`, `Eq`, or `Ord` result while it resides in a `HashMap`/`BTreeMap` is a **logic error**.
- **Consequence Boundary**: Violating these contracts is a **logic error, NOT Undefined Behavior**—the standard collections encapsulate memory safety, but lookups/removals may silently fail, duplicate keys may appear, or operations may panic/leak/loop unexpectedly.
- **Ordering & Hasher stability**: `HashMap`/`HashSet` iteration order is randomized and non-deterministic (never rely on it for snapshots or serialization), and `std`'s `Hash`/`DefaultHasher` output is **not** stable across Rust versions or platforms.
