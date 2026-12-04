# Design Review Protocol & Verification Gates

Use this protocol for multi-boundary reviews, new public extension points, release-compatibility audits, or choosing design verification gates. It turns abstract guidelines into an evidence-driven gate: **who depends on this boundary, what commitment changed, what minimal downstream witness falsifies compatibility, and what verdict the evidence supports.**

## 1. Trace Real Reachability Before Classifying

Do not judge exposure by the `pub` keyword alone. A commitment is externally reachable (**B2/B3**) if downstream code can observe it through any of:
- Crate-root or module `pub use` re-exports, preludes, or `#[doc(hidden)] pub` items expanded by public macros.
- Public function return types, trait methods, associated types, or `impl Trait` hidden types (auto-traits and lifetimes leak even when the concrete type is unnameable).
- Public trait implementations (coherence and method resolution) and Cargo `[features]` (unified across the dependency graph).
- Non-Rust contracts (**B3**): CLI flags/exit codes, FFI ABI/symbols, wire formats, or persisted schemas—even inside a `bin` crate whose Rust types are **B0**.

**Guardrail:** Never apply B2 ceremony (`#[non_exhaustive]`, sealed traits, public typestate) to B0/B1 internals. Conversely, **soundness spans B0–B3 unconditionally**—an unsound private `unsafe` block still makes a safe public API unsound.

## 2. Irreversible Commitment Audit ("Six-Month Reversal Test")

Before approving a B2/B3 design, ask: *if we must reverse this choice in six months—upgrade a dependency major version, borrow from an input, change threading, tighten validation, or add a failure mode—what currently supported consumer breaks?*

| Commitment Surface | What Becomes Irreversible | Common Blind Spot |
|---|---|---|
| **Construct / Match** | `pub` fields, exhaustive `enum`, struct literals | Adding `#[non_exhaustive]` *after* release to an enum, variant, or all-`pub` struct breaks callers (`E0004` / `E0638` / `E0639`) |
| **Implement / Call** | Open trait, required items, supertraits, `dyn` dispatch | Adding a defaulted method can break callers via ambiguity (`E0034`) |
| **Capture / Auto-Traits** | RPIT `use<..>`, `Send`/`Sync`/`Unpin`, implied bounds | Changing a private field to `Rc` silently removes `Send`/`Sync` |
| **Dependencies** | Foreign types in `pub` signatures, bounds, or error downcasts | `pub type Alias = dep::Ty` still exposes `dep`'s nominal type identity |
| **Features & Support** | Feature names, additive behavior, MSRV, `no_std` targets | Workspace `--all-features` hides isolated consumer failures |
| **Behavior & Lifecycle** | Accepted inputs, error classification, panic/cancel/drop semantics | Tightening accepted inputs breaks callers with zero signature diff |

Do not expose a capability unless a real consumer needs it. Defer to `0.x` vs. `1.x` Cargo compatibility ranges and repo conventions for release-policy decisions.

## 3. Plausible Wrong Turn: "The Crate Compiles and Unit Tests Pass"

A candidate change can keep the exact public signature, pass every internal unit test, and still break downstream callers behaviorally. Always lock a **downstream witness** against the prior contract before judging compatibility:

```rust
// Baseline v1 contract: trims Unicode whitespace around numeric IDs.
pub mod v1 {
    pub fn parse_id(raw: &str) -> Result<u32, &'static str> {
        raw.trim().parse().map_err(|_| "invalid id")
    }
}

// Candidate v2: identical signature, stricter input domain.
pub mod v2 {
    pub fn parse_id(raw: &str) -> Result<u32, &'static str> {
        raw.parse().map_err(|_| "invalid id")
    }
}

// Downstream witness captures an existing caller contract.
fn witness_accepts_padded_id(parse: fn(&str) -> Result<u32, &'static str>) -> bool {
    parse(" 42 ") == Ok(42)
}

assert!(witness_accepts_padded_id(v1::parse_id));
assert!(!witness_accepts_padded_id(v2::parse_id)); // Behavioral break -> Block or major bump
```

For every B2/B3 change, pair two witnesses whenever feasible and sanity-check the test itself:
1. **Must-compile / must-pass witness**: representative existing consumer code run against the candidate under the same target and feature set. In a Cargo package, `tests/*.rs` integration tests already compile as an external downstream crate (enforcing `pub` visibility, `#[non_exhaustive]`, `dyn`, and `E0034`); only create a separate temporary crate when verifying Cargo feature unification, `.crate` packaging, or baseline-vs.-candidate dependency swaps.
2. **Intentionally-unsupported witness**: negative assertion or isolated `compile_fail` test proving you did not accidentally promise an unintended capability (e.g., external trait impl on a sealed trait).
3. **Mutation sanity check**: temporarily break the exact commitment a positive witness claims to protect (e.g., add a `T: Clone` bound or drop `Send`) and verify the witness actually fails—preventing false-green tests.

## 4. Automated Verification Gates & Residual Blind Spots

Run the narrowest gate triggered by the change surface in PRs; run the full matrix at release time. **Never download external binaries, install toolchains/targets, or assemble custom sysroots** to satisfy a gate unless the user explicitly asks—if an optional tool (`cargo-semver-checks`, `cargo-hack`, `cargo-deny`, `miri`) or target is unavailable locally, record that gate as `Unverified (missing tool/target)` and proceed with available checks. Never treat a green tool as proof beyond its blind spots:

| Change Surface | Gate Command (if installed) | Residual Blind Spots (Verify Manually) |
|---|---|---|
| **Public Rust API** | `cargo semver-checks -p <pkg> --baseline-version <old> --target <t> --only-explicit-features --features <set>` | Behavioral breaks, some RPIT/lifetime/type-inference/coherence regressions |
| **Cargo Features** | `cargo hack check -p <pkg> --feature-powerset --no-dev-deps` (use `--depth 2` in PRs; run in a clean copy/CI since `--no-dev-deps` temporarily edits `Cargo.toml`) | Runtime behavioral drift when features unify; exclude declared mutually exclusive combos |
| **`no_std` / Targets** | `cargo check -p <pkg> --lib --target <no-std-target> --no-default-features` (repeat with `alloc` if supported) | Host `cfg(test)` pulls in `std`; always compile for a real `no_std` target |
| **MSRV (`rust-version`)** | `cargo +<msrv> check -p <pkg> --lib --no-default-features` (and supported feature sets; Edition 2024 requires `>= 1.85`) | Newer toolchains pass syntax/std APIs unavailable on MSRV (e.g., 1.87 RPITIT `use<..>`) |
| **`unsafe` Internals** | `cargo +nightly miri test -p <pkg> <filter>` (run concurrency tests with multiple seeds) | Unexecuted branches/schedules and missing adversarial callers; green Miri != sound |
| **FFI / `cdylib`** | Bidirectional C/host fixture + layout asserts + native ASan/TSan/UBSan | Standard Miri runs cannot inspect foreign C code; ABI/unwind/allocator pairing needs native tests |
| **Deps & Packaging** | `cargo deny check advisories bans licenses sources`, `cargo tree -d`, `cargo package -p <pkg>` + isolated downstream build | Workspace `cargo test` masks missing packaged files, path deps, and `dev-dependencies` feature leakage |

## 5. Verdict Format & Layer Handoff

Classify every B2/B3 change along two orthogonal axes:
- **Release impact**: `major` / `minor` / `patch` / `possibly-breaking` / `not-applicable`
- **Contract surface**: `API` / `behavior` / `layout-ABI` / `feature-platform`

Record one decision line:
`Boundary & Consumers -> Prior Commitment -> Candidate Change -> Minimal Witness & Config -> Impact & Surface -> Verdict (Pass / Unverified / Block) -> Migration Path`

- **Pass**: Executed evidence covers every touched Language/Soundness obligation and Published Contract.
- **Unverified**: Missing baseline, target/feature matrix, MSRV check, or unexecuted witness—state exactly what is missing.
- **Block**: Known counterexample, soundness gap, or unapproved breaking change without a major/deprecation migration plan.
- Once the contract verdict is **Pass**, hand off internal implementation execution to **`rust-refactoring`** (Layer 2).
