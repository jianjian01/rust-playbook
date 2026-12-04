# Cargo: Resolver 3, Workspace `default-features` & Manifest Keys

- **Applicability**: `Cargo.toml` manifests in single packages and workspaces migrating to `edition = "2024"` (`rustc >= 1.85.0`).
- **Key Differences**:
  1. `edition = "2024"` selects `resolver = "3"` (MSRV-aware dependency resolution) for root packages—**but virtual workspaces must declare `resolver = "3"` explicitly**.
  2. Inherited workspace dependencies with package-level `default-features = false` changed behavior across **three distinct version ranges** (pre-2024, `1.85–1.98`, `>= 1.99`).
  3. Legacy underscore table/key names in `Cargo.toml` are rejected.
- **Official References**:
  - [Rust Edition Guide: Cargo Rust-version aware resolver](https://doc.rust-lang.org/edition-guide/rust-2024/cargo-resolver.html)
  - [Rust Edition Guide: Cargo inherited `default-features`](https://doc.rust-lang.org/edition-guide/rust-2024/cargo-inherited-default-features.html)
  - [Rust Edition Guide: Cargo table and key name consistency](https://doc.rust-lang.org/edition-guide/rust-2024/cargo-table-key-names.html)
  - [Cargo Book: Dependency Resolution (`resolver`)](https://doc.rust-lang.org/cargo/reference/resolver.html)
  - [Cargo Book: `cargo metadata`](https://doc.rust-lang.org/cargo/commands/cargo-metadata.html)

## 1. Dependency Resolver (`resolver = "3"`) & Virtual Workspaces

- **Classification**: **Dependency resolution behavior change** (may select older compatible dependency versions matching `rust-version`).
- **What `resolver = "3"` does**: Includes all `resolver = "2"` feature-unification rules plus `incompatible-rust-versions = "fallback"`, preferring dependency versions compatible with the package's `rust-version` (MSRV).
- **Virtual Workspace Rule (Easy to Miss)**:
  - A workspace **with a root `[package]`** inherits its default `resolver` from the root package's `edition` (`edition = "2024"` -> `resolver = "3"`).
  - A **virtual workspace** (root `Cargo.toml` has `[workspace]` and *no* `[package]`) **cannot infer a resolver from member editions**—if `resolver` is omitted, it remains `resolver = "1"`. To adopt `resolver = "3"` (or `"2"`), declare it explicitly under `[workspace]`.

```toml
# Virtual workspace root Cargo.toml
[workspace]
members = ["crates/*"]
resolver = "3" # Required explicitly; member `edition = "2024"` does NOT set this.
```

- **Global scope**: `resolver` applies globally to the entire workspace, regardless of individual member editions.

## 2. Inherited Workspace Dependencies & `default-features = false`

When `[workspace.dependencies]` declares a dependency with default features enabled (the default, or `default-features = true`), and a member writes:

```toml
[dependencies]
foo = { workspace = true, default-features = false }
```

The behavior depends on **both Edition and Cargo version**:

| Edition | Cargo / `rustc` Version | Behavior |
|---|---|---|
| `2021` (and earlier) | All | Package-level `default-features = false` is **ignored** (default features remain enabled from workspace). |
| `2024` | **`1.85.0` – `1.98.x`** | **Manifest error (rejected)** — Cargo rejects `default-features = false` when the workspace dependency has default features enabled. |
| `2024` | **`>= 1.99.0`** | **Allowed (overrides workspace)** — package-level `default-features = false` disables default features for that member. |

- **Workspace feature unification caveat**: Even on `rustc >= 1.99`, Cargo still unifies features across all members built together in a workspace. If *another* member enables `foo`'s default features, `foo` is compiled with default features enabled during workspace builds.
- **Cross-version safe workspace pattern** (works on `1.85–1.98` and `>= 1.99`): Set `default-features = false` in `[workspace.dependencies]` and opt in to features per member (or `default-features = true` where needed).

## 3. Disallowed Legacy Manifest Table & Key Names

- **Classification**: **Manifest parse error** in Edition 2024 (`rustc >= 1.85.0`).

| Removed (Underscore / Legacy) | Required in Edition 2024 (Hyphenated) |
|---|---|
| `[dev_dependencies]` | `[dev-dependencies]` |
| `[build_dependencies]` | `[build-dependencies]` |
| `default_features = false` | `default-features = false` |
| `crate_type = [...]` | `crate-type = [...]` |
| `proc_macro = true` | `proc-macro = true` |
| `[project]` | `[package]` |

- **Verification**: Run `cargo metadata --no-deps` to validate manifest syntax quickly, and `cargo metadata` (without `--no-deps`) or `cargo check` to inspect the resolved dependency graph under `resolver = "3"`.
