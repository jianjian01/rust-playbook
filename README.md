# Rust Playbook for AI Coding Agents

[![skills.sh](https://skills.sh/b/jianjian01/rust-playbook)](https://skills.sh/jianjian01/rust-playbook)
[![Verify Skills](https://github.com/jianjian01/rust-playbook/actions/workflows/verify.yml/badge.svg)](https://github.com/jianjian01/rust-playbook/actions/workflows/verify.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](./LICENSE)

English | [简体中文](./README.zh-CN.md)

A Rust engineering skill library for AI coding agents. It provides on-demand feature and version references, executable refactoring playbooks, software design contracts, and evidence-driven quality/release review gates so agents make sound engineering judgments within your project's constraints.

## Installation

Install with the [Agent Skills CLI](https://github.com/vercel-labs/skills) (`npx skills`):

```bash
# Install interactively (choose skills and target agents)
npx skills add jianjian01/rust-playbook

# Install all skills globally
npx skills add jianjian01/rust-playbook --all -g

# Install a specific layer only
npx skills add jianjian01/rust-playbook --skill rust-reference
npx skills add jianjian01/rust-playbook --skill rust-refactoring
npx skills add jianjian01/rust-playbook --skill rust-design-guidelines
npx skills add jianjian01/rust-playbook --skill rust-engineering-quality

# Preview available skills without installing
npx skills add jianjian01/rust-playbook --list
```

Or install directly in **Claude Code** via the built-in plugin marketplace:

```bash
/plugin marketplace add jianjian01/rust-playbook
/plugin install rust-playbook@rust-playbook
```

## Four-Layer Architecture

Each layer is packaged as an independent, standard `SKILL.md` skill with strict Single Source of Truth (SSOT) boundaries:

| Layer | Skill | Role | When to Load |
|---|---|---|---|
| **Layer 1** | [`rust-reference`](./skills/rust-reference/SKILL.md) | Verify accurate facts: Rust 2024 Edition, per-release features since 1.85, evaluation semantics, and subtle edge cases | When explicitly checking facts, or when a language/version detail changes an implementation choice |
| **Layer 2** | [`rust-refactoring`](./skills/rust-refactoring/SKILL.md) | Execute bounded refactors, break compiler-error loops, and weigh implementation trade-offs | When refactoring Rust code, diagnosing borrow/lifetime/performance issues, or choosing among competing implementations |
| **Layer 3** | [`rust-design-guidelines`](./skills/rust-design-guidelines/SKILL.md) | Govern public API SemVer, module/crate boundaries, Cargo feature additivity, wire/CLI contracts, and `unsafe`/FFI soundness | When designing or modifying public APIs, traits, Cargo features, wire/CLI formats, or `unsafe`/FFI wrappers |
| **Layer 4** | [`rust-engineering-quality`](./skills/rust-engineering-quality/SKILL.md) | Evaluate code quality, review PRs with evidence, catch false-green tests, and gate release/delivery readiness | When reviewing diffs/PRs, auditing code/test quality, or deciding whether a release candidate is ready to ship |

## How to Use It

Once installed, your AI coding agent automatically discovers these skills and loads the relevant layer on demand based on your task. You can also mention a specific skill explicitly when you want a focused check.

### Typical Workflows

- **Checking version & semantic facts (`rust-reference`)**
  > "Our MSRV is 1.85 on Edition 2024. Can we use `let` chains here, or what's the idiomatic fallback?"
  > "Check if changing this `if let` temporary changes `Drop` order in Rust 2024."

- **Refactoring & weighing trade-offs (`rust-refactoring`)**
  > "Refactor `src/parser.rs` to eliminate unnecessary `.clone()` calls without threading lifetimes across the whole crate."
  > "Compare concrete types vs. enum vs. `dyn Trait` for this internal transport layer."

- **Designing APIs & engineering contracts (`rust-design-guidelines`)**
  > "Review the new public API in `src/client.rs` for SemVer risks, RPIT capture/auto-trait leaks, and panic contracts."
  > "Audit this `unsafe`/FFI wrapper and tighten its `# Safety` and `// SAFETY:` proofs."

- **Reviewing PRs, code quality & release readiness (`rust-engineering-quality`)**
  > "Review this PR diff for newly introduced regressions, lock-scope traps, and missing post-failure tests."
  > "Run a release-readiness audit on this candidate crate (packaging, features, MSRV, and rollback risks)."

### What the Agent Does Automatically

1. **Probes project constraints first**: Inspects `Cargo.toml` (`edition`, `rust-version`, crate type, `[features]`, `[lints]`), `rust-toolchain.toml`, and existing codebase conventions.
2. **Loads only what's needed**: Reads the compact `SKILL.md` routing index, then pulls only the specific `references/*.md` topic relevant to your task.
3. **Defers to project conventions**: Flags trade-offs and exceptions explicitly rather than forcing dogmatic rules.

## Why This Library

This is **not** a Rust tutorial for humans, nor a mirror of the Rust Reference. Modern LLMs already know basic ownership and syntax; what they routinely struggle with in real Rust projects are:

- **Version & semantic blind spots**: Misjudging MSRV, conflating Edition 2021 vs. 2024 semantics, or tripping over subtle evaluation, temporary lifetime, and `Drop` ordering rules.
- **Mediocre or dogmatic implementations**: Reaching for `.clone()` or `Arc<Mutex<T>>` indiscriminately, or over-abstracting when a simpler pattern fits better.
- **Unchecked design boundaries**: Silently breaking SemVer or auto-traits in public APIs, violating Cargo feature additivity, or writing unsound `unsafe`/FFI wrappers.
- **Unverified reviews & false-green releases**: Blocking PRs on style nitpicks while missing partial-commit bugs, lock-scope extensions, false-green tests, or broken `.crate` packages.

`rust-playbook` addresses these gaps with compact, high-signal, progressively disclosed skills written in English for token efficiency and alignment with official Rust diagnostics and terminology.

## Baseline & Scope

- **Version Baseline**: **Rust 2024 Edition (Rust 1.85.0)**, with curated per-release feature notes for every stable Rust release after 1.85 that affects day-to-day coding or MSRV decisions.
- **Domain Scope**: **General-purpose Rust engineering** (`core`, `alloc`, `std`, language semantics, and Cargo conventions). No lock-in to specific async runtimes or web frameworks.
- **Agent Compatibility**: Follows the standard `SKILL.md` specification (YAML frontmatter + progressive disclosure via `references/`). Works with any AI coding agent that supports Agent Skills.

## Design Principles

1. **High signal-to-noise ratio**: Focus on facts, edge cases, and trade-offs that actually change AI output—skip textbook basics.
2. **Progressive disclosure**: Keep top-level `SKILL.md` compact and load specific `references/*.md` on demand.
3. **Context before advice**: Always probe project constraints (`edition`, MSRV, `lib` vs. `bin`, `no_std`, workspace lints) before recommending a pattern.
4. **Project conventions win**: Every guideline includes explicit exceptions and defers to established conventions in the target repository.

## Project Directory & Contents

```text
rust-playbook/
├── README.md
├── README.zh-CN.md
├── LICENSE
├── scripts/
│   └── verify.sh
└── skills/
    ├── rust-reference/                      # Layer 1: Rust 2024, 1.85–1.104+ releases & semantics (31 files)
    │   ├── SKILL.md
    │   └── references/
    │       ├── edition-2024.md
    │       ├── edition-2024/
    │       │   ├── cargo.md
    │       │   ├── if-let-scope.md
    │       │   ├── let-chains.md
    │       │   ├── macros.md
    │       │   ├── patterns-and-inference.md
    │       │   ├── rpit-capture.md
    │       │   ├── rustdoc-and-rustfmt.md
    │       │   ├── standard-library.md
    │       │   ├── tail-expression-scope.md
    │       │   └── unsafe.md
    │       ├── releases/
    │       │   ├── 1.85-1.89.md
    │       │   ├── 1.90-1.94.md
    │       │   ├── 1.95-1.99.md
    │       │   └── 1.100-1.104.md
    │       └── semantics/
    │           ├── async-and-pin.md
    │           ├── atomics-and-memory-model.md
    │           ├── borrowing-and-variance.md
    │           ├── const-evaluation.md
    │           ├── evaluation-and-drop.md
    │           ├── ffi-and-unwinding.md
    │           ├── initialization-and-ownership-transfer.md
    │           ├── io-and-buffering.md
    │           ├── iterators-and-collection-contracts.md
    │           ├── macros-and-derive.md
    │           ├── memory-layout-and-ub.md
    │           ├── numeric-semantics.md
    │           ├── target-and-platform.md
    │           ├── text-and-paths.md
    │           └── traits-and-dispatch.md
    ├── rust-refactoring/                    # Layer 2: Execution protocol & 9 refactoring playbooks (11 files)
    │   ├── SKILL.md
    │   └── references/
    │       ├── 00-refactoring-protocol.md
    │       ├── abstraction-detox-and-types.md
    │       ├── async-concurrency-and-lifecycle.md
    │       ├── borrowing-and-clones.md
    │       ├── data-topology-and-mutability.md
    │       ├── failure-semantics-and-errors.md
    │       ├── performance-and-data-layout.md
    │       ├── profiling-and-benchmarks.md
    │       ├── state-machines-and-recovery.md
    │       └── testability-and-build-health.md
    ├── rust-design-guidelines/              # Layer 3: Design gate & 12 contract guides (13 files)
    │   ├── SKILL.md
    │   └── references/
    │       ├── 00-design-review-protocol.md
    │       ├── cli-and-config-contracts.md
    │       ├── data-format-and-persistence-contracts.md
    │       ├── fallibility-and-async-contracts.md
    │       ├── features-and-platform-support.md
    │       ├── ffi-boundary-contracts.md
    │       ├── modules-crates-and-dependencies.md
    │       ├── opaque-returns-and-auto-traits.md
    │       ├── public-api-semver.md
    │       ├── standard-trait-laws.md
    │       ├── trait-extension-and-dispatch.md
    │       └── unsafe-soundness-contracts.md
    └── rust-engineering-quality/            # Layer 4: Review, test effectiveness & release gate (5 files)
        ├── SKILL.md
        └── references/
            ├── change-review-and-scope.md
            ├── code-quality-and-maintainability.md
            ├── delivery-and-release-readiness.md
            └── test-effectiveness.md
```

## Verification

Every skill's frontmatter, route table, relative links, and Rust 2024 doctests (27 reference files across Layers 2–4) are verified automatically via [`scripts/verify.sh`](./scripts/verify.sh):

```bash
# Run with your default rustdoc toolchain
./scripts/verify.sh

# Or test across multiple installed toolchains
RUSTDOC_TOOLCHAINS="default 1.89" ./scripts/verify.sh
```

## License

Licensed under the [Apache License, Version 2.0](./LICENSE).
