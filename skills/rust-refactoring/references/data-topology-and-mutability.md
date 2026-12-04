# Data Topology & Shared-Mutability Refactoring

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Load when untangling God structs (`E0502`/`E0499`), downgrading `Rc<RefCell<T>>` / `Arc<Mutex<T>>` webs, or breaking self-referential and object-graph lifetime walls.
- **Boundary**: For local `.clone()` / `Cow` / `mem::take` / `HashMap::entry` decisions, see [borrowing-and-clones.md](borrowing-and-clones.md). For exact memory/UB and lock semantics, see L1 [memory-layout-and-ub.md](../../rust-reference/references/semantics/memory-layout-and-ub.md) and [atomics-and-memory-model.md](../../rust-reference/references/semantics/atomics-and-memory-model.md). Hand off externally reachable `pub` or auto-trait (`Send`/`Sync`) changes to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md).

---

## 1. Untangling God Structs & Borrow-Graph Conflicts

- **Trigger & Root Trace**: A central `Engine` / `Session` / `App` struct takes `&mut self` everywhere; borrowing one field while calling another `&mut self` method hits `E0502`/`E0499`. Trace which fields actually share an **invariant** vs. merely sit in the same struct.
- **Do-Nothing Gate**: Leave a small private struct intact if the conflict occurs once on a cold path where a tiny `Copy`/short clone is clearer than splitting types.
- **Plausible Wrong Turn**: Wrapping conflicting fields in `RefCell<T>` to keep `&self` methods. Nested helper calls silently turn compile-time borrow checks into runtime `BorrowMutError` panics.
- **Bounded Progression**: First try zero-layout-change destructuring (`let Self { catalog, audit, .. } = self;`). When conflicts recur across many methods, split by **mutation cadence & invariant boundary**:

```rust
pub struct Catalog {
    prices: Vec<(u64, u64)>, // (item_id, price)
}

pub struct AuditLog {
    flagged_ids: Vec<u64>,
}

impl AuditLog {
    pub fn record(&mut self, item_id: u64) { self.flagged_ids.push(item_id); }
}

pub struct Store {
    catalog: Catalog,
    audit: AuditLog,
}

impl Store {
    pub fn audit_expensive(&mut self, threshold: u64) {
        // Disjoint sub-struct borrows: zero extra clone to satisfy the borrow checker, zero `RefCell`.
        for &(item_id, price) in &self.catalog.prices {
            if price >= threshold {
                self.audit.record(item_id);
            }
        }
    }
}

let mut store = Store {
    catalog: Catalog { prices: vec![(1, 20), (2, 500)] },
    audit: AuditLog { flagged_ids: Vec::new() },
};
store.audit_expensive(100);
assert_eq!(store.audit.flagged_ids, vec![2]);
```

- **Compiler-Cannot-Check Invariant & Failure to Provoke**: Never split two fields that must stay synchronized (e.g., `items: Vec<T>` and `index: HashMap<K, usize>`) into independently mutable sub-structs—keep coupled invariants in one sub-struct whose methods update both together.

---

## 2. Downgrading `Rc<RefCell<T>>` / `Arc<Mutex<T>>` Webs

- **Trigger & Root Trace**: Shared-mutability wrappers threaded through private helpers to emulate OOP references, causing `BorrowMutError` panics, lock contention, or reference-count cycles. Trace whether there are truly **multiple concurrent owners**, or one owner that can pass `&mut T` down the call stack.
- **Do-Nothing Gate**: Keep `Cell<T>` for cheap `Copy` single-thread counters/flags, `OnceLock<T>` for write-once lazy init, and `Arc<Mutex<T>>` when cross-thread shared mutation is genuinely required with short critical sections.
- **Plausible Wrong Turn**: Replacing `Rc<RefCell<T>>` with `Arc<Mutex<T>>` "for safety." On the same thread, a re-entrant lock on `std::sync::Mutex` **may panic or deadlock** depending on the OS/implementation (see L1 [atomics-and-memory-model.md](../../rust-reference/references/semantics/atomics-and-memory-model.md)).

| Pattern (Prefer Leftmost Viable) | Concurrency | Failure Mode | Best For |
|---|---|---|---|
| Owned / `&mut T` param | Compile-time | None (compile error) | Single owner passing mutable access down stack |
| `Cell<T>` | Single-thread (`!Sync`) | No borrow panics (`set` still drops old `T`) | Small `Copy` counters, flags, cached primitives |
| `OnceLock<T>` | Multi-thread (`Sync`) | Recursive init unspecified (panic/deadlock); panic leaves unset | Write-once lazy initialization |
| `RefCell<T>` | Single-thread (`!Sync`) | Runtime `BorrowMutError` panic | Rare single-thread callback seams |
| `Arc<Mutex<T>>` | Multi-thread | Contention / panic-or-deadlock on re-lock / poison | Genuine cross-thread shared mutable state |

```rust
use std::cell::Cell;

// Downgrading `RefCell<u64>` -> `Cell<u64>` removes borrow guards and re-entrant borrow panics.
pub struct RequestCounter {
    count: Cell<u64>,
}

impl RequestCounter {
    pub fn new() -> Self { Self { count: Cell::new(0) } }
    pub fn inc(&self) -> u64 {
        let next = self.count.get().saturating_add(1);
        self.count.set(next);
        next
    }
}

let c = RequestCounter::new();
assert_eq!(c.inc(), 1);
assert_eq!(c.inc(), 2);
```

- **Failure to Provoke**: Add a re-entrant callback test (outer method invokes a callback that reads/updates the same state) and check `u64::MAX` overflow policy.

---

## 3. Self-Referential & Object-Graph Traps: Handles vs. References

- **Trigger & Root Trace**: Trees with parent links, graphs, ASTs, or structs storing both `nodes: Vec<Node>` and `&Node` into that `Vec`, hitting `E0597`/`E0515` or `Rc` cycles. Separate **node identity** from **storage lifetime** with typed handles into an owning store.
- **Do-Nothing Gate**: If references never outlive a single query, compute borrowed views on demand (`fn parent(&self, id: NodeId) -> Option<&Node>`). Do not build a generational arena for a tiny append-only structure.
- **Plausible Wrong Turn**: Storing raw `*const Node` into a `Vec<Node>` with `unsafe`—a reallocating `push` invalidates every pointer, and **accessing through that dangling pointer is UB**—or building `Rc<RefCell<Node>>` cycles that leak memory whenever `Weak` is missed.

```rust
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct NodeId(usize);

pub struct Node { pub label: String, pub parent: Option<NodeId> }

pub struct Tree { nodes: Vec<Node> }

impl Tree {
    pub fn new() -> Self { Self { nodes: Vec::new() } }

    // Validate `parent` before pushing so a foreign `NodeId(nodes.len())` cannot self-parent.
    pub fn add(&mut self, label: impl Into<String>, parent: Option<NodeId>) -> Option<NodeId> {
        if let Some(p) = parent {
            if p.0 >= self.nodes.len() { return None; }
        }
        let id = NodeId(self.nodes.len());
        self.nodes.push(Node { label: label.into(), parent });
        Some(id)
    }

    pub fn parent_of(&self, id: NodeId) -> Option<&Node> {
        let parent_id = self.nodes.get(id.0)?.parent?;
        self.nodes.get(parent_id.0)
    }
}

let mut tree = Tree::new();
let root = tree.add("root", None).unwrap();
let child = tree.add("child", Some(root)).unwrap();
assert_eq!(tree.add("bad", Some(NodeId(2))), None); // Rejects self-parent / out-of-bounds ID
assert_eq!(tree.parent_of(child).map(|n| n.label.as_str()), Some("root"));
```

- **Compiler-Cannot-Check Invariants & Failure to Provoke**:
  1. **Stale-handle ABA on slot reuse**: Plain `NodeId(usize)` is safe for append-only stores or non-reused tombstone slots (`Vec<Option<Node>>`). Once deleted slots are **reused**, keep stable slots (never `Vec::remove`/`swap_remove`, which shift/relocate live indices) and add a `(index, generation)` handle. Test: insert `A`, delete `A`, insert `B` into the same slot, assert `get(id_a)` is `None`.
  2. **Cross-store aliasing**: An in-bounds `NodeId` from `tree_a` still resolves to a different node in `tree_b`; only pass handles back to the `Tree` instance that created them (or tag handles with a store ID).
