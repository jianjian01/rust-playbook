---
name: rust-design-guidelines
description: Enforce Rust software design contracts, public API stability (SemVer), module and crate boundaries, Cargo feature additivity, standard trait implementations, panic/fallibility contracts, and unsafe soundness boundaries. Use when designing or modifying public APIs, cross-module or cross-crate interfaces, traits, Cargo features, or unsafe wrappers. Do not use for isolated private-function refactoring or pure Rust version lookups.
---

# Rust Design Guidelines (Layer 3: Contracts & Architecture)

Protect long-term API soundness, SemVer compatibility, and module boundaries when designing or reviewing cross-module and public Rust interfaces.

## 1. Probe Project Constraints First

Before evaluating design contracts, establish the boundary you are working on:

1. `Cargo.toml` (workspace + crate): crate type (`lib` vs. `bin`), version (`0.x` vs. `1.x` SemVer expectations), `[features]`, `default-features`, `no_std` support, and `[lints]`.
2. Visibility surface: Is the item `pub`, `pub(crate)`, or private? Is it re-exported at the crate root or prelude?
3. Existing crate conventions: How does this codebase currently handle errors, builders, trait bounds, feature flags, and `unsafe`? **Existing project conventions take precedence** unless they violate soundness.

## 2. Route to the Right Design Contract

Load **only** the reference file(s) covering the architectural surface being changed:

| Design Surface / Review Trigger | Reference File |
|---|---|
| Adding, changing, or deprecating `pub` types, fields, enum variants, trait methods, or generic bounds; `#[non_exhaustive]`; sealed traits; SemVer hazard checks | `references/public-api-semver.md` |
| Module hierarchy, visibility (`pub` vs. `pub(crate)`), re-exports/preludes, crate dependency direction, Cargo feature additivity & `no_std` hygiene | `references/modules-and-crates.md` |
| Implementing standard traits (`Debug`, `Clone`, `Copy`, `Default`, `PartialEq`/`Eq`/`Hash`, `From`/`TryFrom`, `Display`/`Error`, `Send`/`Sync`), trait design ergonomics | `references/standard-traits.md` |
| Deciding between `Result`, `Option`, and `panic!`; encoding invariants in types; `# Errors` / `# Panics` doc contracts | `references/fallibility-panics.md` |
| Writing or auditing `unsafe` blocks, `unsafe fn`, `unsafe trait`, FFI boundaries, soundness invariants, and `// SAFETY:` comments | `references/unsafe-contracts.md` |

## 3. Design Review Protocol

- **Distinguish `Must` from `Should`**:
  - **Must** (hard invariants): Memory/type soundness (`unsafe` contracts), Cargo feature additivity, `Eq`/`Hash`/`Ord` consistency, and explicit SemVer-break warnings on published APIs.
  - **Should** (engineering guidelines): Trait completeness, builder/type-state ergonomics, module cohesion, and doc completeness.
- **Flag SemVer & soundness risks explicitly**: Whenever a change can break downstream callers or weaken an `unsafe` invariant, call it out before proposing code.
- **Keep private internals light**: Do not impose public-API ceremony (e.g., `#[non_exhaustive]`, sealed traits, over-engineered wrappers) on `pub(crate)` or private modules unless justified by internal boundary clarity.
