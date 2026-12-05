# Repository Guide for Maintainer Agents (`rust-playbook`)

This repository ships four standalone, composable Rust engineering Agent Skills under `skills/`:

- **`skills/rust-reference`** (Layer 1): Verified Rust language semantics, Edition 2024 deltas, and per-release MSRV compatibility (`1.85+`). Strictly factual—no style dogma.
- **`skills/rust-refactoring`** (Layer 2): Bounded, behavior-preserving internal refactors, borrow/concurrency fixes, and implementation trade-offs (edits code).
- **`skills/rust-design-guidelines`** (Layer 3): Externally relied-on B2/B3 contracts—public API SemVer, traits, Cargo features/`no_std`, wire/CLI formats, and `unsafe`/FFI soundness.
- **`skills/rust-engineering-quality`** (Layer 4): Read-only PR/code reviews, false-green test audits, and evidence-backed delivery/release gates (never edits code).

## Hard Invariants

1. **Progressive disclosure & lean routers**: Keep each `SKILL.md` concise (~50–70 lines) as a router; place deep playbooks and examples in `references/`. Do **not** add a root-level `SKILL.md`.
2. **Clean trigger boundaries**: Write YAML `description` fields around the user's deliverable and high-signal task triggers. Never overlap L2 (code edits) with L4 (read-only reviews), and explicitly exclude trivial typo edits.
3. **Standalone-install safety & no speculative pre-loading**: Every skill must work when installed alone (`npx skills add ... --skill <name>`). Never bare-cite another skill's `references/*.md` filename; hand off by skill name + purpose with an executable fallback, and never instruct agents to speculatively pre-load sibling skills.
4. **Rust 1.85.0 doctest compatibility**: Every runnable ` ```rust ` block in L2–L4 `references/*.md` must pass `rustdoc --test --edition 2024` on **Rust 1.85.0+** as well as latest stable. Mark post-1.85 API examples ` ```rust,ignore ` with an explicit `// Requires Rust 1.XX+` comment.
5. **No unrequested network/download steps**: Never instruct agents to run `curl`/`wget`, `cargo install`, or `rustup ... add` during local reviews or gates unless explicitly authorized.
6. **Keep local eval artifacts out of commits**: Do not commit local `evals/` runs or temporary build outputs.

## Required Verification

Before committing any change to `skills/`, `scripts/`, `README*.md`, or `.claude-plugin/marketplace.json`, run:

```bash
./scripts/verify.sh
```

When editing code snippets or L1 edition/version examples, also verify against the 1.85.0 baseline toolchain if installed:

```bash
RUSTDOC_TOOLCHAINS="1.85.0 default" ./scripts/verify.sh
```
