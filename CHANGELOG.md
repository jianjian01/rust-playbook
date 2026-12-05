# Changelog

All notable changes to `rust-playbook` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-05

Initial public release of `rust-playbook`—a four-layer, standalone-installable Rust engineering skill library for AI coding agents.

### Added
- **Layer 1 (`skills/rust-reference`)**:
  - Rust 2024 Edition migration topics (`rpit-capture`, `if-let-scope`, `tail-expression-scope`, `let-chains`, `unsafe`, `patterns-and-inference`, `macros`, `standard-library`, `cargo`, `rustdoc-and-rustfmt`).
  - Per-release feature stabilization and MSRV fallback guides covering **Rust 1.85.0 – 1.100.0+**.
  - 15 Rust 2024 baseline language semantics reference docs (evaluation/drop, borrowing/variance, traits/dispatch, memory layout/UB, initialization/ownership transfer, FFI/unwinding, atomics, async/Pin, const evaluation, macros/derive, iterators/collections, numeric semantics, I/O buffering, text/paths, target/platform).
  - Independent constraint probing separating effective `edition` (including workspace inheritance and Cargo's `2015` default), actual toolchain, and declared MSRV.
- **Layer 2 (`skills/rust-refactoring`)**:
  - Execution protocol with Do-Nothing Gate, surviving-invariant checklist, and two-cycle re-diagnosis circuit breaker.
  - 11 production refactoring playbooks covering borrowing/clones, data topology, abstraction detox, failure semantics, async concurrency/cancellation, state machines, performance/layout, profiling/benchmarks, testability/build health, and safe modernization (`modernizing-idioms.md`).
- **Layer 3 (`skills/rust-design-guidelines`)**:
  - B0–B3 boundary classification, irreversible commitment audit, and downstream witness protocol.
  - 12 contract guides covering public API SemVer, RPIT/auto-traits, trait extension/`dyn` dispatch, standard trait laws, module/crate boundaries, Cargo feature additivity/`no_std`, fallibility/async contracts, `unsafe` soundness, FFI, wire/persistence formats, and CLI/config contracts.
- **Layer 4 (`skills/rust-engineering-quality`)**:
  - Read-only review protocol separating Finding, Evidence (`Verified` / `Inferred` / `Unverified`), and Verdict (`Pass` / `Unverified-Hold` / `Block`).
  - 4 quality guides covering maintainability, PR change review & regression cases, test effectiveness against false-green suites, and delivery/release readiness.
- **Verification & Distribution**:
  - Automated `scripts/verify.sh` + GitHub Actions CI checking YAML frontmatter, routes, README links, standalone-safe intra-skill cross-references, `.claude-plugin/marketplace.json`, 27 L2–L4 Rust 2024 doctests (verified across Rust 1.85.0+), and 12 L1 Edition/version matrix assertions.
  - `.claude-plugin/marketplace.json` for Claude Code plugin marketplace support and `AGENTS.md` maintainer guide.
  - Security & hygiene guardrails: untrusted-input prompt-injection defense (`W011`), no unrequested outbound network/binary downloads, and anti-cascade pre-loading rules.

[0.1.0]: https://github.com/jianjian01/rust-playbook/releases/tag/v0.1.0
