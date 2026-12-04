# Borrowing, Clones & Value-Flow Refactoring

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Load when eliminating `.clone()`, resolving `E0382`/`E0505`/`E0507`/`E0515`/`E0597`, choosing `&str` vs. `Cow` vs. `Arc<str>`, or fixing `HashMap::entry` key-allocation traps.
- **Boundary**: For NLL/reborrowing/variance rules, see L1 [borrowing-and-variance.md](../../rust-reference/references/semantics/borrowing-and-variance.md). For God structs, `RefCell`/`Mutex` webs, or object graphs, see [data-topology-and-mutability.md](data-topology-and-mutability.md). If changing externally reachable `pub` signatures, hand off to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md).

---

## 1. `.clone()` Elimination vs. Lifetime & Retained-Buffer Contagion

- **Trigger & Root Trace**: Repeated `.clone()` calls in hot paths—or an aggressive clone-removal pass that threads `<'a>` through 5 structs and breaks `'static` task spawning. Trace who owns the backing buffer, how long it lives, and whether the data mutates after creation.
- **Do-Nothing Gate (check first)**: **Keep `.clone()`** when (a) it is on a cold path (startup/config/error) and cleanly separates two owners, (b) borrowing would force `'a` onto a `pub` struct or `'static` task, or (c) copying a small slice lets a **large backing buffer** (e.g., a 4 MB raw frame) drop immediately ([performance-and-data-layout.md](performance-and-data-layout.md)).
- **Plausible Wrong Turn**: Mechanically replacing `String` with `Cow<'a, str>` across structs (adds lifetimes and branch overhead even when most values are owned), or using `Arc<String>` (two heap allocations / double indirection) instead of `Arc<str>`.

| Representation | Best When | Cost / Hazard |
|---|---|---|
| `&str` / `&[T]` | Synchronous read-only view within caller's stack frame | Cannot outlive backing buffer; blocks `'static` tasks |
| `Cow<'a, str>` | Hot path is **predominantly borrowed**, occasional transform allocates | Adds `'a` lifetime; net loss if almost always `Owned` |
| `String` / `Vec<T>` | Independent mutable owner or small copy detaching from huge buffer | O(N) heap copy on every `.clone()` |
| `Arc<str>` / `Arc<[T]>` | Immutable data cloned frequently across tasks/caches | Single allocation (vs. `Arc<String>`'s double indirection); O(1) refcount clone |

```rust
use std::borrow::Cow;
use std::sync::Arc;

// Hot-path conditional transform: zero allocation when already lowercase.
pub fn normalize_header(raw: &str) -> Cow<'_, str> {
    if raw.bytes().all(|b| !b.is_ascii_uppercase()) {
        Cow::Borrowed(raw)
    } else {
        Cow::Owned(raw.to_ascii_lowercase())
    }
}

// Both `Arc<str>` and `Arc<String>` clone in O(1); `Arc<str>` eliminates the extra heap hop
// (note: converting an existing owned `String` into `Arc<str>` copies the bytes once).
#[derive(Clone)]
pub struct WorkerTag(Arc<str>);

impl WorkerTag {
    pub fn new(name: &str) -> Self { Self(Arc::from(name)) }
    pub fn as_str(&self) -> &str { &self.0 }
}

assert!(matches!(normalize_header("content-type"), Cow::Borrowed("content-type")));
assert!(matches!(normalize_header("Content-Type"), Cow::Owned(ref s) if s == "content-type"));
let tag = WorkerTag::new("ingest-eu");
assert_eq!(tag.clone().as_str(), "ingest-eu");
```

- **Failure to Provoke**: For `Cow`, assert `matches!(out, Cow::Borrowed(_))` on the fast path so future refactors cannot silently regress every call into `Cow::Owned`.

---

## 2. Moving Out of `&mut self` Without Cloning (`mem::take` / `mem::replace`)

- **Trigger & Root Trace**: `E0507` ("cannot move out of `self.field` which is behind a mutable reference") when draining a batch or transitioning a state field in place.
- **Do-Nothing Gate**: Skip `mem::take` if `T::default()` allocates or does non-trivial work. Also note that `mem::take` **transfers the `Vec`'s capacity** to the returned batch—if the queue refills repeatedly on a hot loop, `drain(..)` or buffer reuse avoids repeated reallocations ([performance-and-data-layout.md](performance-and-data-layout.md)).
- **Plausible Wrong Turn**: `let batch = self.pending.clone(); self.pending.clear();` (full element copy), or wrapping every field in `Option<T>` + `.unwrap()`.

```rust
use std::mem;

pub struct BatchQueue {
    pending: Vec<String>,
}

impl BatchQueue {
    pub fn drain_batch(&mut self) -> Vec<String> {
        mem::take(&mut self.pending) // O(1) move; leaves empty Vec (capacity moves with batch)
    }
}

let mut q = BatchQueue { pending: vec!["job-1".into(), "job-2".into()] };
assert_eq!(q.drain_batch(), vec!["job-1", "job-2"]);
assert!(q.drain_batch().is_empty());
```

- **Compiler-Cannot-Check Invariant & Failure to Provoke**: When using `mem::replace` to move a state value out, transform it, and write it back, an early `?` or panic midway leaves `self` permanently in the placeholder state ([state-machines-and-recovery.md](state-machines-and-recovery.md)). Test the error/panic path and assert `self` remains valid.

---

## 3. `HashMap::entry` Double-Lookup vs. Hot-Path Key Allocation

- **Trigger & Root Trace**: Either `if map.contains_key(&k) { map.get_mut(&k).unwrap()... }` (double hash + `unwrap()`), or `map.entry(key.to_owned()).or_insert_with(...)` allocating a `String` on every hit.
- **Do-Nothing Gate**: If the key is `Copy` (`u64`) or already owned, `map.entry(key)` is already optimal—leave it alone.
- **Plausible Wrong Turn**: Blindly applying "always use `entry()`" to a `HashMap<String, V>` queried with `key: &str`. On a 99% hit-rate hot path, `key.to_owned()` allocates and immediately drops a `String` on every hit.

```rust
use std::collections::HashMap;

pub fn increment_hit(counts: &mut HashMap<String, u64>, key: &str) -> u64 {
    // Keep the early-return shape so NLL ends the `get_mut` borrow before `insert`
    // (avoid `.unwrap_or_else(|| counts.insert(...))`, which conflicts with the live borrow).
    if let Some(count) = counts.get_mut(key) {
        *count = count.saturating_add(1); // Explicit overflow policy; 0 allocs on hit
        return *count;
    }
    counts.insert(key.to_owned(), 1); // Allocate key only on miss
    1
}

let mut counts = HashMap::new();
assert_eq!(increment_hit(&mut counts, "/health"), 1);
assert_eq!(increment_hit(&mut counts, "/health"), 2);
```

- **NLL & Failure to Provoke**: If a refactored helper must **return `&mut V`** from `if let Some(v) = map.get_mut(key) { return v; }`, `rustc` hits the NLL conditional-return limitation (see L1 [borrowing-and-variance.md](../../rust-reference/references/semantics/borrowing-and-variance.md)). Test miss, hit, and `u64::MAX` overflow behavior, and keep key `Hash`/`Eq` consistent (L1 [iterators-and-collection-contracts.md](../../rust-reference/references/semantics/iterators-and-collection-contracts.md)).
