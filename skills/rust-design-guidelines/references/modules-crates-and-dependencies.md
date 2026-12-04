# Module Boundaries, Crate Splits & Dependency Leakage

Use this guide when structuring modules, deciding whether to split a crate, designing re-exports/preludes, or auditing whether third-party types leak across your `pub` API. For Cargo feature matrices and `no_std` support, see `features-and-platform-support.md`.

## 1. Invariant Ownership & Module vs. Crate Split Threshold

Start by naming **which module owns each invariant** and **which direction dependencies may point**. Keep visibility as narrow as possible:
- **Private**: Owns data invariants and `unsafe` internals (soundness boundary is the module and its submodules, not the `unsafe {}` block).
- **`pub(crate)` / `pub(super)`**: Internal seams shared across sibling modules without SemVer ceremony.
- **`pub` facade**: Expose one canonical path via crate-root `pub use` where helpful; keep preludes minimal (or omit them) to avoid downstream glob-import collisions.

**Reject "if in doubt, split the crate."** Every extra crate adds orphan-rule friction, duplicate boilerplate, and SemVer coordination. Split a crate only when you need at least one concrete boundary:

| Valid Reason to Split a Crate | Keep as a Module Instead |
|---|---|
| Independent publishing or SemVer cadence (`core` vs. `cli` / adapters) | Lockstep internal helpers only used by one package |
| Compiler-enforced dependency direction or target isolation (`no_std` core vs. `std`/OS driver, `*-sys` FFI) | Internal grouping that does not require compiler-enforced acyclic boundaries (`pub(crate)` hides from outside, not between sibling modules) |
| Proc-macro crate requirement, or measured build bottleneck (`cargo build --timings`) | Speculative "clean architecture" splits with no measured benefit |

## 2. Four Surfaces Where Third-Party Types Leak

Exposing a foreign crate's type in your public API couples your SemVer to that dependency's nominal type identity: upgrading `dep 1.x -> 2.x` becomes a **major breaking change** for downstream consumers that pass/receive `dep 1.x` types directly, rely on `dep 1.x` trait impls, or downcast to `dep 1.x` errors.

Audit all four leakage surfaces on **B2** APIs:
1. **Signatures & aliases**: `pub fn parse(x: dep::Input) -> dep::Output` or `pub type Id = dep::Id;` (a type alias provides **zero** nominal isolation).
2. **Public bounds & associated types**: `pub fn encode<T: dep::Codec>(...)` or `type Inner = dep::Frame`.
3. **Public trait impls**: `impl dep::Trait for MyType` (typically gated behind an explicit optional interop feature).
4. **Committed error downcasting**: Avoid committing to `err.source().downcast_ref::<dep::Error>()` by default; if intentionally exposed, govern `dep` as a public dependency.

**Intentional interop is valid—accidental coupling is not.** If exposing a ubiquitous ecosystem type is a deliberate interop goal, document it as a public dependency (its major bumps are your major bumps); otherwise isolate it behind a crate-owned type.

## 3. Plausible Wrong Turn: "`pub type` Isolates the Dependency"

Exposing `pub type Record = dep::Record;` or `pub use dep::Record;` ties your public API to `dep`'s nominal type identity—any consumer exchanging values with `dep 1.x` breaks when you upgrade to `dep 2.x`. Convert foreign representations at a private adapter boundary so your public facade stays invariant across dependency major upgrades:

```rust
mod third_party_v1 {
    pub struct WireItem { pub id: u64, pub label: String }
}

mod third_party_v2 {
    pub struct WireItem { pub id: u64, pub label: String, pub version: u8 }
}

pub mod api {
    #[derive(Debug, PartialEq, Eq)]
    pub struct Record {
        id: u64,
        label: String,
    }

    impl Record {
        pub fn id(&self) -> u64 { self.id }
        pub fn label(&self) -> &str { &self.label }
    }

    // Public facade never names `third_party_v1` or `third_party_v2`.
    pub fn fetch_v1() -> Record {
        let raw = super::third_party_v1::WireItem { id: 7, label: "ok".into() };
        Record { id: raw.id, label: raw.label }
    }

    pub fn fetch_v2() -> Record {
        let raw = super::third_party_v2::WireItem { id: 7, label: "ok".into(), version: 2 };
        Record { id: raw.id, label: raw.label }
    }
}

fn main() {
    assert_eq!(api::fetch_v1(), api::fetch_v2());
    assert_eq!(api::fetch_v2().id(), 7);
}
```

## 4. Dependency Hygiene & Verification Gate

- Inspect duplicate major versions with `cargo tree -d` and check advisories, licenses, and banned crates with `cargo deny check advisories bans licenses sources`.
- Run `cargo package -p <pkg>` and compile an **isolated downstream fixture** against the packaged crate to catch workspace/path-dependency leaks and unintended public-dependency coupling.
- For intentional public dependencies, keep a downstream fixture that imports both your crate and the public dependency so any major-version type split fails immediately.
