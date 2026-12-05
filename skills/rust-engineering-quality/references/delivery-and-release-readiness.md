# Delivery, Packaging & Release Readiness

Use this guide when planning a release, auditing a release candidate, debugging "green in workspace, broken for consumers" failures, or checking whether a new maintainer can safely operate and roll back a release.

## 1. Two Release-Review Modes & Two-Stage Isolation

- **Pre-release planning**: Evaluate commits since **this package's last published version/tag** (in multi-crate workspaces, do not blindly use the repo's latest global tag), recommend the minimum SemVer bump and verification matrix; do not block on unbumped version metadata yet.
- **Final candidate gate**: Evaluate a concrete commit/tag and actual built/packaged artifacts. Issue **`Pass`**, **`Unverified-Hold`**, or **`Block`** bound to that exact commit. **Any subsequent commit invalidates a prior `Pass`.**
- **Two-stage credential isolation**: `cargo check`, `cargo package`, and `cargo test` execute arbitrary `build.rs` and proc-macro code—merely unsetting `GH_TOKEN` is insufficient if host creds or `CARGO_REGISTRY_TOKEN` are reachable. Run candidate verification in an **unprivileged, credential-free runner**; inject short-lived publishing tokens only in a separate trusted publish stage after the commit is frozen.

## 2. Scale Evidence to the Shipped Artifact

| Artifact | Minimum Shipping Evidence | Common "Workspace-Green" Trap |
|---|---|---|
| **Library crate** | `cargo package -p <pkg>` **and** applicable `--no-default-features --features <feat>` (plain `--features f` still enables `default`!), plus an **isolated downstream consumer** built from the unpacked `.crate` with matching features; `cargo semver-checks --baseline-rev <pkg-last-tag>` (or a published crates.io baseline only when network access is explicitly authorized) | Workspace `--all-features` and default `cargo package` pass while `include` omits an `include_bytes!` asset used under a non-default feature |
| **CLI / binary** | Commit `Cargo.lock` and build with `--locked`; run the **actual release binary** in a clean env (not via Cargo's dynamic-lib search paths) checking exit codes, stdout/stderr, and non-TTY stdio | Testing only internal functions while breaking arg parsing, exit codes, or piped stdout |
| **Service / stateful app** | Backward/forward data compatibility & rollback drill with representative historical data (Layer 3), actionable diagnostics without secret leaks, and explicit rollback signals | Destructive startup migrations making rollback to the previous binary impossible |

## 3. Exact Build-Evidence Boundaries & `build.rs` Hygiene

Never conflate three distinct levels of evidence:
1. **`cargo check --target <t>`**: Type-checks target code (it *does* compile and link **host** `build.rs` / proc-macros), but **does not verify that final target artifacts link**.
2. **`cargo build --target <t>`**: Generates code for selected targets and proves linking **only for targets that actually link** (`bin`, `cdylib`, or a downstream executable witness). Building a library `rlib` alone does **not** catch unresolved FFI symbols until a final consumer links.
3. **Target execution / smoke run**: Proves behavior **only on the executed paths** of the selected binary (cross-target `cargo run --target <t>` requires a configured runner; emulators do not replace real-hardware/dynamic-lib checks).

**`build.rs` rules:**
- **Never confuse `HOST` with `TARGET`**: `cfg!(target_os = ...)` in `build.rs` inspects the **host**; read `CARGO_CFG_TARGET_OS` / `CARGO_CFG_TARGET_ARCH` / `CARGO_CFG_TARGET_POINTER_WIDTH`.
- **Write outputs only to `OUT_DIR`** (note: `OUT_DIR` persists across rebuilds); never mutate `src/` or access the network.
- **Emit exact rebuild triggers**: Print `cargo::rerun-if-changed=<path>` (Cargo **1.77+**; use `cargo:` if MSRV < 1.77). Use `cargo::rerun-if-env-changed=<VAR>` for **external** env vars passed to Cargo (not Cargo-injected vars like `TARGET`).

```rust
#[derive(Debug, PartialEq, Eq)]
pub enum LinkStrategy { Posix, Windows, Custom(String) }

/// Put shared build helpers in a module included by `build.rs` or a build-dep (`build.rs` cannot
/// `use` the crate's own library). Call with `std::env::var("CARGO_CFG_TARGET_OS").ok().as_deref()`.
pub fn choose_link_strategy(target_os: Option<&str>) -> LinkStrategy {
    match target_os {
        Some("windows") => LinkStrategy::Windows,
        Some("linux" | "macos" | "freebsd") => LinkStrategy::Posix,
        Some(other) => LinkStrategy::Custom(other.to_owned()),
        None => LinkStrategy::Custom("unknown".to_owned()),
    }
}

assert_eq!(choose_link_strategy(Some("windows")), LinkStrategy::Windows);
assert_eq!(choose_link_strategy(Some("linux")), LinkStrategy::Posix);
assert_eq!(choose_link_strategy(None), LinkStrategy::Custom("unknown".into()));
```

## 4. Reproducibility & 10-Minute Handover Gate

- **Reproducible inputs**: Apps/binaries commit `Cargo.lock` (`--locked` pins Cargo resolution; full reproducibility also requires pinned toolchains via `rust-toolchain.toml` and linker/build inputs). Run `cargo deny check advisories bans licenses sources` (`cargo audit` covers advisories only, not bans/licenses/sources).
- **10-minute handover**: A new maintainer can clone, run documented test/release gates, identify affected deployed versions from logs/changelog, and locate short ADRs for irreversible decisions.
- **Never make unrequested outbound network requests** (`curl`/`wget` probes to crates.io or external URLs), download external binaries, install toolchains/targets, or assemble custom sysroots to satisfy a gate unless explicitly requested; if a baseline tag, registry check, or tool is unavailable locally, report that gate explicitly as **`Unverified-Hold`** (not `Pass`).
