# Performance, Allocations & Data-Layout Refactoring

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Load when fixing allocation hotspots, retained-memory regressions, intermediate `.collect()` pipelines, large enum variants, container complexity traps, or unbuffered I/O.
- **Boundary**: For `Iterator`/`size_hint` contracts, `BufReader`/`BufWriter` error semantics, and compile-time vs. runtime `target_feature` rules, see L1 [iterators-and-collection-contracts.md](../../rust-reference/references/semantics/iterators-and-collection-contracts.md), [io-and-buffering.md](../../rust-reference/references/semantics/io-and-buffering.md), and [target-and-platform.md](../../rust-reference/references/semantics/target-and-platform.md).

---

## 1. Measure First & Beware Proxy-Metric Traps

- **Trigger & Root Trace**: A "zero-copy" or allocation-reduction refactor lowers allocation count in a microbenchmark, yet increases **retained memory (RSS)** or **tail latency** under real traffic.
- **Do-Nothing Gate (check first)**: Do **not** optimize cold paths or complicate lifetimes/APIs without before/after profiling under representative load (see [profiling-and-benchmarks.md](profiling-and-benchmarks.md)). Revert if the claimed win does not materialize.
- **Plausible Wrong Turn**: Keeping a slice or refcounted sub-slice into a **4 MB** raw request/file buffer to avoid copying a 32-byte token. The zero-copy handle pins the entire 4 MB backing buffer in memory until the last tiny token drops—a small owned copy lets the large buffer free immediately (see [borrowing-and-clones.md](borrowing-and-clones.md)).
- **Failure to Provoke**: Compare **retained memory** and **p99 latency** alongside allocation count before promoting a zero-copy rewrite.

---

## 2. Eliminating Intermediate Allocations & Safe Buffer Reuse

- **Trigger & Root Trace**: Pipelines calling `.collect::<Vec<_>>().into_iter()` between stages, `format!` inside hot loops, or `Vec::remove(0)` (O(N²) shifting).
- **Do-Nothing Gate**: Do **not** rewrite a clear `for` loop with early returns into a convoluted `try_fold` chain—LLVM optimizes both similarly.
- **Plausible Wrong Turn**:
  1. Reusing a scratch `String`/`Vec` across requests via `.clear()` **without a capacity cap**—one 16 MB outlier permanently pins 16 MB per worker.
  2. Calling `Vec::with_capacity(untrusted_len)` directly on a network-supplied length—enables instant OOM DoS (cap or grow incrementally).
  3. Eagerly calling `format!(...)` or allocating telemetry/log strings inside hot loops even when the log level is disabled—defer formatting behind lazy log macros or level checks.

```rust
use std::fmt::Write as _;

const MAX_RETAIN_CAP: usize = 4096;

// Assumes plain unescaped tokens; real CSV output requires quoting/escaping delimiters.
pub fn join_tokens(buf: &mut String, cols: &[&str]) {
    buf.clear();
    for (i, col) in cols.iter().enumerate() {
        if i > 0 { buf.push(','); }
        let _ = write!(buf, "{col}"); // Writes into reused buffer; 0 per-item String allocs
    }
}

pub fn reset_if_oversized(buf: &mut String) {
    if buf.capacity() > MAX_RETAIN_CAP {
        // `shrink_to` only guarantees a lower bound; replace the buffer to enforce a hard ceiling.
        *buf = String::with_capacity(64);
    }
}

let mut scratch = String::with_capacity(64);
join_tokens(&mut scratch, &["a", "b", "c"]);
assert_eq!(scratch, "a,b,c");
scratch.push_str(&"x".repeat(MAX_RETAIN_CAP + 1));
reset_if_oversized(&mut scratch);
assert!(scratch.capacity() <= MAX_RETAIN_CAP);
```

- **Failure to Provoke**: Feed an oversized outlier input (`> MAX_RETAIN_CAP`) followed by a normal input and assert `scratch.capacity() <= MAX_RETAIN_CAP`.

---

## 3. Data Layout: Large `enum` Variants, Containers & AoS vs. SoA

- **Trigger & Root Trace**: A hot `Vec<Event>` or `Result<T, BigError>` where one rare 256-byte variant inflates every element's footprint, hurting cache locality—or O(N²) `Vec::remove(0)` / linear scans on large collections.
- **Do-Nothing Gate**: Do **not** box a variant if the large variant is the *common* case (adds a heap alloc + pointer chase on every hit), and do **not** convert AoS (`Vec<Record>`) to SoA (`struct Records { xs: Vec<f32>, ys: Vec<f32> }`) without profiling cache misses.
- **First Bounded Patch**: Box only **rare, oversized variants** and guard hot type sizes with an inline `const` assertion (`rustc >= 1.79`). Replace `Vec::remove(0)` with `VecDeque::pop_front()`, or `Vec::swap_remove()` when order is irrelevant:

```rust
pub struct BigPayload([u8; 256]);

pub enum Event {
    Tick(u64),
    Rare(Box<BigPayload>), // Keeps hot `Event` small instead of 264+ bytes
}

const { assert!(size_of::<Event>() <= 16); }

let mut items = vec![10, 20, 30];
let removed = items.swap_remove(0); // O(1) when element order does not matter
assert_eq!(removed, 10);
assert_eq!(items, vec![30, 20]);
```

- **Failure to Provoke**: Verify whether any caller relies on element order before switching `remove` to `swap_remove`; keep `const { assert!(size_of::<T>() <= ...); }` in tests to catch accidental layout bloat.

---

## 4. I/O Batching & Low-Level Optimization Discipline

- **Trigger & Root Trace**: Unbuffered per-line/per-byte `File::read`/`File::write` syscalls in loops, or temptation to jump straight to `unsafe`/SIMD before fixing algorithmic or syscall overhead.
- **Plausible Wrong Turn**: Wrapping a `Write` in `BufWriter` and letting it drop without calling `.flush()?`—`BufWriter::drop` silently ignores flush errors, and even after an earlier `write`/`flush` returns `Err`, `BufWriter::drop` still attempts a final flush of remaining buffered bytes (L1 [io-and-buffering.md](../../rust-reference/references/semantics/io-and-buffering.md)).
- **First Bounded Patch**: Batch syscalls with `BufReader`/`BufWriter` + explicit `.flush()?`:

```rust
use std::io::{BufWriter, Write};

pub fn write_lines(sink: impl Write, lines: &[&str]) -> std::io::Result<()> {
    let mut out = BufWriter::new(sink);
    for line in lines {
        writeln!(out, "{line}")?;
    }
    out.flush() // Surface buffered write errors explicitly before drop
}

let mut dest = Vec::new();
write_lines(&mut dest, &["one", "two"]).unwrap();
assert_eq!(dest, b"one\ntwo\n");
```

- **Optimization Escalation Gate**: Only reach for runtime CPU dispatch / SIMD / `unsafe` after profiling proves the safe batched algorithm is the bottleneck; always keep a safe portable fallback and hand off `unsafe` invariants to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md).
