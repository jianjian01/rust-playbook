# Cargo Features, `no_std` & Platform Support Contracts

Use this guide when adding or changing `[features]`, optional dependencies, `no_std`/`alloc` support, target-specific APIs, or `rust-version` (MSRV). For diagnosing local workspace feature-masking regressions during internal refactoring, hand off to the **`rust-refactoring`** skill (when installed, see its testability and build-health playbook); if installed standalone, inspect feature unification directly with `cargo tree -e features -p <pkg>` and an isolated package build (`--no-default-features`).

## 1. The Feature Additivity Law (`S ⊆ T`)

Cargo unifies features per resolved package instance within each dependency/target group (Resolver 2 and 3 separate host/build/proc-macro and inactive target deps, but still unify all normal dependencies targeting the same platform). Therefore, **every supported feature set must be strictly additive**: if a downstream consumer compiles and passes its behavioral contract with feature set `S`, it must still compile and uphold that contract when another crate enables `T ⊇ S`.

| Pattern | Contract Status | Rule & Alternative |
|---|---|---|
| `default = ["std"]`, `std = ["alloc", "dep/std"]` | **Correct (additive)** | Model `no_std` by disabling `default-features`, never via a negative `no_std` feature |
| `#[cfg(feature = "extra")]` adding new methods, modules, or trait impls | **Typically additive, still possibly-breaking** | New inherent methods can shadow trait methods (`E0061`) and new impls (e.g., `Display` -> `ToString`) can trigger `E0034`; verify with the same downstream witness before and after |
| `#[cfg(feature = "fast")]` swapping a public return type or changing semantics | **Broken (non-additive)** | Expose a separate type/function or runtime selector instead of mutating existing APIs |
| Mutually exclusive backend features (`tls-a` vs. `tls-b` with `compile_error!`) | **Fragile** | Prefer additive backends + explicit selection; if unavoidable, document as unsupported under unification and exclude that pair from powerset gates |
| `my_feat = ["dep/feat"]` vs. `my_feat = ["dep?/feat"]` | **Distinct contracts** | `dep/feat` *enables* optional `dep`; weak `dep?/feat` only forwards `feat` if `dep` is already enabled (use `dep:` syntax to avoid leaking implicit feature names) |
| Removing/renaming a feature, dropping a sub-feature from `default`/another feature, or gating previously unconditional `pub` items | **Major SemVer break** | Treat `[features]` names and their enabled capabilities as public API |

## 2. Plausible Wrong Turn: Mutating Existing APIs Behind a Feature

Replacing `fn checksum(&[u8]) -> u32` with `fn checksum(&[u8]) -> u64` under `#[cfg(feature = "wide")]` passes `cargo test` in isolation, but breaks any consumer expecting `u32` as soon as a sibling dependency enables `wide`. Keep the base API invariant and make the new capability additive:

```rust
// Standard crate-root `no_std` + additive `alloc`/`std` skeleton:
// #![cfg_attr(not(feature = "std"), no_std)]
// #[cfg(feature = "alloc")] extern crate alloc;

pub mod hasher {
    // Base contract: signature and return value never change when extra features unify.
    pub fn checksum32(bytes: &[u8]) -> u32 {
        bytes.iter().fold(0u32, |acc, &b| acc.wrapping_add(u32::from(b)))
    }

    // Additive extension: new entry point gated by `#[cfg(feature = "wide")]` in a real crate.
    pub fn checksum64(bytes: &[u8]) -> u64 {
        bytes.iter().fold(0u64, |acc, &b| acc.wrapping_add(u64::from(b)))
    }
}

let base: u32 = hasher::checksum32(b"rust");
let wide: u64 = hasher::checksum64(b"rust");
assert_eq!(u64::from(base), wide);
```

Verify additive contracts with **two isolated downstream consumers** (one enabling only `S`, one also enabling `T`) built together so Cargo actually unifies features, reusing the base assertions.

## 3. `no_std`, Target Matrix & MSRV Policy

- **Host `cargo test` does not prove `no_std`:** The test harness and `dev-dependencies` pull in `std` on the host. A `no_std` claim is `Unverified` until `--lib --no-default-features` (and `--features alloc` if supported) compiles on a real `no_std` target (e.g., `thumbv7em-none-eabihf`).
- **MSRV (`rust-version`) policy:** Cargo does not enforce whether an MSRV bump is minor or major—your crate's documented policy does (Edition 2024 requires `rust-version >= 1.85`). Before using newer syntax or std APIs (check `rust-reference`), confirm whether bumping MSRV is permitted in the target release.

## 4. Verification Gate

Run only the checks whose tool, target, or toolchain is **already installed locally**. Never run `rustup target add`, `rustup toolchain install`, `cargo install`, or download external binaries/sysroots unless the user explicitly asks—record unrun checks as `Unverified (missing tool/target)`.

```bash
# 1. Supported feature powerset (run in a clean copy/CI; `--no-dev-deps` temporarily edits Cargo.toml)
#    Use `--exclude-features` if you explicitly document mutually exclusive pairs.
cargo hack check -p <pkg> --feature-powerset --no-dev-deps --depth 2
cargo hack check -p <pkg> --feature-powerset --no-dev-deps

# 2. Real no_std target checks (repeat for `--features alloc` if supported)
cargo check -p <pkg> --lib --target <no-std-target> --no-default-features

# 3. MSRV check on the declared rust-version toolchain (default AND no-default-features)
cargo +<msrv> check -p <pkg> --lib
cargo +<msrv> check -p <pkg> --lib --no-default-features
```
