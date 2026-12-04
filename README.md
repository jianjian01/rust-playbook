# rust-skills

English | [简体中文](./README.zh-CN.md)

A Rust engineering skill library for AI coding agents. It provides on-demand feature and version references, idiomatic refactoring guides, and software design guidelines so agents can make sound engineering judgments within your project's constraints.

## Installation

Install with the [Agent Skills CLI](https://github.com/vercel-labs/skills) (`npx skills`):

```bash
# Install interactively (choose skills and target agents)
npx skills add jianjian01/rust-skills

# Install all skills globally
npx skills add jianjian01/rust-skills --all -g

# Install a specific layer only
npx skills add jianjian01/rust-skills --skill rust-reference
npx skills add jianjian01/rust-skills --skill rust-refactoring
npx skills add jianjian01/rust-skills --skill rust-design-guidelines

# Preview available skills without installing
npx skills add jianjian01/rust-skills --list
```

## Three-Layer Architecture

Each layer is packaged as an independent, standard `SKILL.md` skill with distinct trigger boundaries:

| Layer | Skill | Role | When to Load |
|---|---|---|---|
| **Layer 1** | [`rust-reference`](./skills/rust-reference/SKILL.md) | Verify accurate facts: Rust 2024 Edition, per-release features since 1.85, evaluation semantics, and subtle edge cases | When explicitly checking facts, or when a language/version detail changes the implementation choice |
| **Layer 2** | [`rust-refactoring`](./skills/rust-refactoring/SKILL.md) | Identify decision drivers, compare trade-offs, and spot anti-patterns | When refactoring, reviewing code, or choosing among multiple reasonable implementations |
| **Layer 3** | [`rust-design-guidelines`](./skills/rust-design-guidelines/SKILL.md) | Evaluate API contracts, module responsibilities, and engineering invariants | When designing or changing public APIs, cross-module boundaries, traits, or `unsafe` contracts |

## How to Use It

Once installed, your AI coding agent automatically discovers these skills and loads the relevant layer on demand based on your task. You can also mention a specific skill explicitly when you want a focused check.

### Typical Workflows

- **Checking version & semantic facts (`rust-reference`)**
  > "Our MSRV is 1.85 on Edition 2024. Can we use `let` chains here, or what's the idiomatic fallback?"
  > "Check if changing this `if let` temporary changes `Drop` order in Rust 2024."

- **Refactoring & weighing trade-offs (`rust-refactoring`)**
  > "Review `src/parser.rs` for unnecessary `.clone()` calls and suggest cleaner ownership patterns."
  > "Should this error type be an enum or boxed? Evaluate the trade-offs for this library crate."

- **Designing APIs & engineering contracts (`rust-design-guidelines`)**
  > "Review the new public API in `src/client.rs` for SemVer risks, standard trait implementations, and panic contracts."
  > "Audit this `unsafe` wrapper and tighten its `SAFETY` invariants."

### What the Agent Does Automatically

1. **Probes project constraints first**: Inspects `Cargo.toml` (`edition`, `rust-version`, crate type, `[lints]`), `rust-toolchain.toml`, and existing codebase conventions.
2. **Loads only what's needed**: Reads the compact `SKILL.md` routing index, then pulls only the specific `references/*.md` topic relevant to your task.
3. **Defers to project conventions**: Flags trade-offs and exceptions explicitly rather than forcing dogmatic rules.

## Why This Library

This is **not** a Rust tutorial for humans, nor a mirror of the Rust Reference. Modern LLMs already know basic ownership and syntax; what they routinely struggle with in real Rust projects are:

- **Version & semantic blind spots**: Misjudging MSRV, conflating Edition 2021 vs. 2024 semantics, or tripping over subtle evaluation, temporary lifetime, and `Drop` ordering rules.
- **Mediocre or dogmatic implementations**: Reaching for `.clone()` or `Arc<Mutex<T>>` indiscriminately, or over-abstracting when a simpler pattern fits better.
- **Unchecked design boundaries**: Accidentally breaking SemVer in public APIs, misusing Cargo features, or writing unsound `unsafe` wrappers.

`rust-skills` addresses these gaps with compact, high-signal, progressively disclosed skills written in English for token efficiency and alignment with official Rust diagnostics and terminology.

## Baseline & Scope

- **Version Baseline**: **Rust 2024 Edition (Rust 1.85.0)**, with curated per-release feature notes for every stable Rust release after 1.85 that affects day-to-day coding or MSRV decisions.
- **Domain Scope**: **General-purpose Rust engineering** (`core`, `alloc`, `std`, language semantics, and Cargo conventions). No lock-in to specific async runtimes or web frameworks.
- **Agent Compatibility**: Follows the standard `SKILL.md` specification (YAML frontmatter + progressive disclosure via `references/`). Works with any AI coding agent that supports Agent Skills.

## Repository Structure

```text
rust-skills/
├── README.md
├── README.zh-CN.md
├── LICENSE
└── skills/
    ├── rust-reference/            # Layer 1: features, releases (1.85+), semantic edge cases
    │   ├── SKILL.md
    │   └── references/
    ├── rust-refactoring/          # Layer 2: trade-offs, anti-patterns, refactoring guides
    │   ├── SKILL.md
    │   └── references/
    └── rust-design-guidelines/    # Layer 3: public API, SemVer, module & unsafe contracts
        ├── SKILL.md
        └── references/
```

## Design Principles

1. **High signal-to-noise ratio**: Focus on facts, edge cases, and trade-offs that actually change AI output—skip textbook basics.
2. **Progressive disclosure**: Keep top-level `SKILL.md` compact and load specific `references/*.md` on demand.
3. **Context before advice**: Always probe project constraints (`edition`, MSRV, `lib` vs. `bin`, `no_std`, workspace lints) before recommending a pattern.
4. **Project conventions win**: Every guideline includes explicit exceptions and defers to established conventions in the target repository.

## License

Licensed under the [Apache License, Version 2.0](./LICENSE).
