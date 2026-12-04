# Code Quality, Invariants & Maintainability

Use this guide when evaluating whether Rust functions, data structures, and modules are clear, trustworthy, and cheap to change. Judge code by **interface depth, invariant integrity, and next-change cost**—never by raw line counts or blind DRY slogans.

## 1. Deep Modules, Control Flow & Anti-False-Positive Rules

| Principle | What Good Looks Like | Red Flag (or False-Positive Guard) |
|---|---|---|
| **Deep vs. shallow modules** (Ousterhout) | Small, honest interface hiding complex state rules and invariants; callers never orchestrate 4 ordered steps manually | Anemic all-`pub` structs forcing callers to maintain invariants, or pass-through 5-line wrappers created only to shrink a linear function |
| **Push `if`s up, `for`s down** (matklad) | Parse/branch once at the boundary; inner helpers take validated types as straight-line code and process batches inside | Passing `Option<T>` / raw `&str` deep into inner helpers that repeat `if let Some` or re-validate the same check |
| **Honest signatures & `&mut` buffers** | Replace boolean blindness (`run(x, true, false)`) with enums; avoid hidden `&mut` side effects | **Do NOT false-positive flag intentional caller-buffer reuse** (`fn encode(&self, out: &mut Vec<u8>)`); distinguish **logical length cap**, **allocated `Vec::capacity()`**, and **post-error buffer state** |
| **Explicit bounds** (TigerStyle) | Bounded queues, buffers, and loop iterations with explicit failure on limit reached | Unbounded growth or recursion on untrusted input |
| **Precise naming** | Domain nouns (`ByteRange`, `http::Request`) | Weasel words (`Manager`, `Helper`, `Data`, `Info`) or stuttering prefixes (`http::HttpRequest`) |

## 2. Invariant Bypass Audit & Pure-Observation Assertions

Adding a private field and a validated constructor (`try_new`) is only half the check. Audit **every entry point** that can construct or mutate the type:
- Can `#[derive(Default)]`, `Deserialize`, a `pub` `From` conversion, or a `&mut` getter/setter bypass the constructor? (Note: if `0..0` is valid under `start <= end`, `#[derive(Default)]` is **not** a bug; if the type promises `start < end`, deriving `Default` bypasses `try_new`!)
- Are derived fields (like `count: usize` alongside `items: Vec<T>`) eliminated in favor of a single source of truth (`items.len()`)?
- Are coupled `Option`/bool fields collapsed into an `enum` without over-wrapping private primitives?

**Assertion rule (TigerStyle / `debug-assertions` trap):** Type systems guard structure; assertions guard logic. **Never put required side effects inside `debug_assert!`**: verify under a delivery profile where `debug-assertions = false` (the default for `--release`, unless overridden in `Cargo.toml`) so stripping `debug_assert!` cannot drop required mutations.

```rust
use std::collections::VecDeque;

// Positive non-false-positive example: `start <= end` allows empty `0..0`, so `Default` is valid.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct ByteRange {
    start: usize,
    end: usize,
}
impl ByteRange {
    pub fn try_new(start: usize, end: usize) -> Option<Self> {
        (start <= end).then_some(Self { start, end })
    }
    pub fn len(self) -> usize { self.end - self.start }
}

// Strict invariant: `start < end` (non-empty). Deriving `Default` here would bypass `try_new`!
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NonEmptyRange {
    start: usize,
    end: usize,
}
impl NonEmptyRange {
    pub fn try_new(start: usize, end: usize) -> Option<Self> {
        (start < end).then_some(Self { start, end })
    }
    pub fn len(self) -> usize { self.end - self.start }
}

// Intentional caller-buffer reuse (valid Rust—do NOT flag): enforces logical `cap` (not
// pre-allocated `Vec::capacity()`) and preserves `out` unchanged on error.
pub fn append_bounded(out: &mut Vec<u8>, chunk: &[u8], cap: usize) -> Result<(), &'static str> {
    if out.len().checked_add(chunk.len()).is_none_or(|n| n > cap) {
        return Err("logical length cap exceeded");
    }
    out.extend_from_slice(chunk);
    debug_assert!(out.len() <= cap); // Pure observation: safe when `debug-assertions = false`
    Ok(())
}

// Side effect runs unconditionally; `debug_assert_eq!` only observes.
let mut q = VecDeque::from([1u8, 2]);
let popped = q.pop_front(); // NEVER inline `q.pop_front()` inside `debug_assert_eq!`
debug_assert_eq!(popped, Some(1));
assert_eq!(popped, Some(1));
assert_eq!(q, VecDeque::from([2]));

assert_eq!(ByteRange::try_new(0, 0), Some(ByteRange::default()));
assert_eq!(ByteRange::try_new(2, 5).map(ByteRange::len), Some(3));
assert_eq!(ByteRange::try_new(5, 2), None);
assert_eq!(NonEmptyRange::try_new(0, 0), None);
assert_eq!(NonEmptyRange::try_new(2, 5).map(NonEmptyRange::len), Some(3));

let mut buf = vec![1, 2];
assert!(append_bounded(&mut buf, &[3, 4], 3).is_err());
assert_eq!(buf, vec![1, 2]); // Failed write leaves caller buffer untouched
assert!(append_bounded(&mut buf, &[3], 3).is_ok());
assert_eq!(buf, vec![1, 2, 3]);
```

## 3. Modification Cost (Change Locality) & Clippy Hygiene

Test structure with one concrete upcoming change (*"add a new rejection reason"* or *"support a new target"*):
- **Rule fragmentation (real defect)**: One business rule is duplicated across multiple modules (scattered string checks or unnecessary `_ =>` wildcards); adding a case causes shotgun surgery. Consolidate into one owner with exhaustive `match` (note: external `#[non_exhaustive]` enums legitimately require `_ =>`).
- **Accidental DRY (premature coupling)**: Two independent policies happen to look similar today; merging them behind flags raises future change cost—keep them separate.
- **Clippy tiers**: Fix `correctness` (deny) / `suspicious` (warn) or justify with `#[expect(..., reason = "...")]` (Rust >= 1.81); treat `perf`/`style`/`complexity` as signals, not dogma; **never** enable `clippy::restriction` wholesale.
