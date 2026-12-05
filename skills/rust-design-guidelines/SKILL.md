---
name: rust-design-guidelines
description: Design, evolve, and protect compatibility of published Rust crates and public APIs across minor/major releases: SemVer breaking changes (structs, enums, traits, function behavior), Cargo features and no_std, wire/CLI formats, and unsafe/FFI soundness. Use whenever changing a published crate's public API, preparing a minor release, or auditing contract compatibility. Do not use for trivial typo edits, private internal refactors (use rust-refactoring), or read-only PR reports (use rust-engineering-quality).
---

# Rust Design Guidelines (Layer 3: Contracts & Architecture)

Protect downstream commitments, module boundaries, and memory soundness by answering three questions before approving a design: **who can rely on this boundary, who must uphold each guarantee, and what minimal downstream evidence proves the commitment still holds?**

## 1. Probe Project & Classify the Boundary First

Inspect `Cargo.toml` (workspace + crate: `lib` vs. `bin`, `0.x` vs. `1.x` release policy, `edition`, `rust-version`, `[features]`, `no_std`, `[lints]`) and trace actual reachability (crate-root re-exports, `#[doc(hidden)]` macro paths, trait impls, exported symbols), then classify the boundary:

| Tier | Boundary | Default Governance |
|---|---|---|
| **B0** | Private internals, `bin`-only modules | No SemVer ceremony; favor simplicity and exhaustive matching |
| **B1** | `pub(crate)`, unpublished internal workspace crates with no external consumers (published lockstep crates remain **B2**) | Verify internal callers; do not simulate crates.io SemVer |
| **B2** | Externally reachable `lib` `pub` API, re-exports, macros, Cargo features | Full commitment audit, SemVer classification, downstream witness |
| **B3** | CLI, FFI ABI, wire format, persisted data, plugin protocol | Audit layout, behavior, and format compatibility beyond Rust types |

**Soundness spans B0–B3 unconditionally:** private `unsafe` can still make a public safe entry point unsound. Existing repo conventions govern style unless they violate soundness or a published contract.

## 2. Route by Design Surface

Load **`references/00-design-review-protocol.md`** for multi-boundary reviews, release migrations, or choosing verification gates. Otherwise load **1** primary contract file (at most 1 secondary if risks cross surfaces):

| Design Surface / Review Trigger | Reference File |
|---|---|
| Boundary classification, irreversible commitment audit, downstream witnesses, automated gate matrix & tool blind spots (`cargo-semver-checks`, `cargo-hack`, Miri, `cargo-deny`) | `references/00-design-review-protocol.md` |
| Reachable `pub` paths, `#[non_exhaustive]`, struct/enum construction & matching, validated constructors/builders/config evolution, deprecation & re-export transitions | `references/public-api-semver.md` |
| RPIT / RPITIT lifetime capture (`use<..>`), silent `Send`/`Sync`/`Unpin` loss via private fields or hidden types, generic bound placement & implied bounds | `references/opaque-returns-and-auto-traits.md` |
| Open vs. sealed traits, `dyn` compatibility (`Self: Sized`), default methods (`E0034`), blanket impls & coherence, `async fn` in traits `Send` commitments | `references/trait-extension-and-dispatch.md` |
| `Eq`/`Hash`/`Ord` consistency, `Borrow` vs. `AsRef`, `Deref` pitfalls, `From` vs. `TryFrom`, `Copy`/`Default` evolution debt, `Display` stability vs. redacted `Debug` | `references/standard-trait-laws.md` |
| Invariant ownership & dependency direction, module vs. crate split threshold, third-party type leakage across `pub` APIs, dependency hygiene | `references/modules-crates-and-dependencies.md` |
| Cargo feature additivity & unification, additive `std`/`no_std` modeling, `dep/feat` vs. `dep?/feat`, MSRV policy, powerset & real `no_std` target verification | `references/features-and-platform-support.md` |
| `Option`/`Result`/`panic!` contracts, `# Errors`/`# Panics` actionable clauses, post-failure state & retry/reconciliation, async cancellation, drop-handle vs. task-stop, Sans-IO boundaries | `references/fallibility-and-async-contracts.md` |
| Non-local soundness & module privacy boundary, adversarial safe callers (panic, `mem::forget`, reentrancy, untrusted safe traits), `PhantomData`/variance, `unsafe impl Send/Sync`, `# Safety`/`// SAFETY:` | `references/unsafe-soundness-contracts.md` |
| `*-sys`/wrapper/`cdylib` layering, ABI-safe types & `repr(C)`/`repr(transparent)`, pointer-to-ref validation, allocator pairing, callback quiescence, `"C"` vs. `"C-unwind"`, Edition 2024 `unsafe extern`/attrs, DLL boundaries | `references/ffi-boundary-contracts.md` |
| Wire formats, on-disk persistence, backward/forward compatibility, rollback safety, unknown fields/variants, truncated/partial writes, immutable golden fixtures | `references/data-format-and-persistence-contracts.md` |
| CLI exit codes, stdout vs. stderr separation, `--json` machine output, config precedence (CLI > env > file > default), non-interactive/TTY behavior | `references/cli-and-config-contracts.md` |

## 3. Execute the Design Gate

1. **Inventory irreversible commitments**: Ask what breaks if you must reverse this choice in six months—construction/matching, trait implementation/dispatch, opaque capture/auto-traits, leaked third-party types, feature combinations, or observable error/cancellation behavior. Do not expose capabilities without a real consumer need.
2. **Enforce three obligation tiers**:
   - **Language & Soundness (Hard Block)**: Memory/type safety, FFI ABI, and `unsafe` invariants—including never relying on safe trait impls (`Hash`, `Ord`, `Read`, `Deref`) to prevent UB.
   - **Published Contracts (Policy-Bound)**: SemVer compatibility (per `0.x`/`1.x` policy), Cargo feature additivity, declared MSRV/target/`no_std` support, documented `# Errors`/`# Panics`/cancellation semantics, and standard trait semantic laws (logic bugs if broken).
   - **Design Conventions (Evidence-Driven)**: Builders, crate splits, common trait coverage, Sans-IO separation. Record rationale when deviating; never block on taste.
3. **Require a downstream witness**: Never treat "crate compiles and unit tests pass" as proof of compatibility. For B2/B3 changes, run a minimal downstream caller under the target feature/platform matrix (a written-only, unexecuted witness yields **`Unverified`**, never `Pass`), and record one decision line:
   **`Boundary & Consumers -> Prior Commitment -> Candidate Change -> Minimal Witness & Config -> Impact & Surface -> Verdict (Pass / Unverified / Block) -> Migration Path`**.

## 4. Anti-Dogma Guardrails & Layer Handoffs

- **Never** impose B2 ceremony (`#[non_exhaustive]`, sealed traits, public typestate, speculative crate splits) on B0/B1 code.
- **Never** add `unsafe impl Send`/`Sync` to satisfy a guideline, or declare compatibility/soundness without running the applicable gate and noting its blind spots.
- **Hand off cleanly (no speculative pre-loading; standalone-safe—if a companion skill is not installed, deliver the full contract audit verifiable at this layer and mark missing facts as `Unverified`)**:
  - Need an exact language/Edition 2024/MSRV fact missing from this layer (`use<..>` stabilization, coherence, `unsafe extern` syntax, resolver rules)? Consult **`rust-reference`** (Layer 1); if unavailable, verify with the local toolchain or record as `Unverified`.
  - Contract is fixed and you are executing a non-trivial internal implementation refactor? Hand off to **`rust-refactoring`** (Layer 2); if unavailable, keep edits bounded to the agreed contract and verify invariants with targeted tests.
