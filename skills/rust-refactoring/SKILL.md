---
name: rust-refactoring
description: Evaluate Rust implementation trade-offs, spot common anti-patterns, and guide idiomatic refactoring across ownership/borrowing, clone elimination, error handling, abstractions (generics vs. dyn, newtype, typestate), concurrency/async pitfalls, and memory/performance. Use when refactoring existing Rust code, reviewing code quality, or choosing among multiple reasonable implementations. Do not use for pure version/semantic fact lookups or public API SemVer/contract governance.
---

# Rust Refactoring (Layer 2: Trade-Offs & Idiomatic Practice)

Help choose between competing Rust implementations by surfacing **decision drivers**, comparing **concrete trade-offs**, and identifying **anti-patterns**—without forcing dogmatic rewrites.

## 1. Probe Project Constraints First

Before recommending a refactor, inspect the project context:

1. `Cargo.toml` (workspace + crate): `edition`, `rust-version`, `[lints]` (clippy/rustc settings), crate type (`lib` vs. `bin`), and existing dependencies (do not introduce new crates unless justified and requested).
2. `clippy.toml` / `.cargo/config.toml` (if present): project-specific thresholds and lint rules.
3. Scope of the code under review: hot path vs. cold path, public API vs. private implementation, `std` vs. `no_std`.

## 2. Route by Code Smell or Decision Point

Load **only** the 1–2 reference files matching the problem at hand:

| Code Smell / Decision Point | Reference File |
|---|---|
| Excessive `.clone()`, fighting the borrow checker, `Arc<Mutex<T>>` overuse, `String` vs. `&str` vs. `Cow<'_, str>`, struct borrow splitting, interior mutability (`Cell`/`RefCell`/`OnceLock`) | `references/ownership-borrowing.md` |
| `unwrap()`/`expect()` in library paths, flat `String` errors, `Box<dyn Error>` vs. enum errors, error granularity, losing context on conversion | `references/error-handling.md` |
| Static dispatch (generics) vs. dynamic dispatch (`dyn Trait`), boolean blindness, primitive obsession, newtype / typestate trade-offs, premature or leaky abstractions | `references/abstractions-types.md` |
| Holding `std::sync::MutexGuard` across `.await`, lock contention/ordering, cancellation safety, channel/shared-state selection, blocking inside async contexts | `references/concurrency-async.md` |
| Unnecessary `Vec`/heap allocations, `.collect()` in intermediate pipelines, slice vs. owned inputs, large enum variants, zero-copy trade-offs | `references/memory-performance.md` |

## 3. Refactoring & Decision Protocol

1. **Name the decision drivers first**: State what actually matters here (e.g., allocation frequency, borrow ergonomics, binary size, compile time, API stability, readability).
2. **Compare viable options**: Briefly contrast 2–3 realistic approaches with their costs, rather than presenting one pattern as universal truth.
3. **Preserve behavior by default**: Keep refactors semantically equivalent unless the user explicitly asks to change behavior or fix a bug.
4. **Apply the escape hatch**: If a simpler pattern (e.g., an inexpensive `.clone()` on a cold path or a small concrete type instead of a generic) is clearer and has negligible cost, explicitly recommend **not** refactoring it.
5. **Respect project conventions**: Match the repository's existing error style, naming, and idioms over generic preferences.
