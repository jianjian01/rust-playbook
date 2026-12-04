# `let` Chains in `if` and `while`

- **Applicability**: Chaining one or more `let <pat> = <expr>` conditions with boolean expressions using `&&` inside `if` or `while`.
- **Key Requirement**: Requires **both** `edition = "2024"` **and** **`rustc >= 1.88.0`**. It is *not* available on Edition 2021 (even on newer compilers) and *not* available on `rustc 1.85.0–1.87.x` (even on Edition 2024).
- **Behavior to Preserve**: Left-to-right **short-circuit evaluation** and **binding dependencies** (later clauses using bindings introduced by earlier `let` clauses) when writing MSRV-compatible fallbacks.
- **Official References**:
  - [Rust Edition Guide: `let` chains](https://doc.rust-lang.org/edition-guide/rust-2024/let-chains.html)
  - [Rust 1.88.0 Release Announcement](https://blog.rust-lang.org/2025/06/26/Rust-1.88.0/)

## Edition vs. Toolchain vs. `rust-version` Matrix

| `edition` | Actual `rustc` | `Cargo.toml` `rust-version` | `let` chains compile? |
|---|---|---|---|
| `2021` | Any (including `>= 1.88.0`) | Any or omitted | **No** (compile error: `let` expressions in this position are unstable / Edition 2024 only) |
| `2024` | `1.85.0` – `1.87.x` | Any or omitted | **No** (compile error: unstable feature) |
| `2024` | `>= 1.88.0` | Omitted or `>= 1.88` | **Yes** |
| `2024` | `>= 1.88.0` | `1.85` – `1.87` | Compiles on local `rustc >= 1.88`, **violates declared MSRV** (fails on the actual MSRV toolchain in CI; do not rely solely on `clippy::incompatible_msrv`, which may not flag syntax features like `let` chains) |

> `rust-version` in `Cargo.toml` is optional metadata for Cargo's MSRV-aware resolver (`resolver = "3"`) and tooling. The compiler enforces Edition and its own `rustc` version—always check both the declared `rust-version` (if present) and the project's CI MSRV policy before adopting `let` chains.

## Why Edition 2024 Is Required

`let` chains depend on Edition 2024's [`if let` temporary scope](./if-let-scope.md) so temporaries created in chained scrutinees drop reliably before `else` branches and between `while` iterations.

## Minimal Example & Compatible Fallbacks

### Edition 2024 (`rustc >= 1.88.0`)

```rust
fn check_access(
    lookup_user: impl FnOnce() -> Option<u32>,
    is_active: impl FnOnce(u32) -> bool,
    fetch_role: impl FnOnce(u32) -> Option<&'static str>,
) -> bool {
    if let Some(uid) = lookup_user()
        && is_active(uid)
        && let Some(role) = fetch_role(uid)
        && role == "admin"
    {
        true
    } else {
        false
    }
}
```

### Compatible Fallback (`rustc < 1.88.0` or Edition 2021)

When rewriting a `let` chain for older MSRV or Edition 2021, **preserve both binding dependencies (`uid`) and short-circuit order** (`fetch_role` must NOT run if `is_active(uid)` is `false`).

**Correct fallback (nested `if let` / `if`)**:

```rust
fn check_access_compat(
    lookup_user: impl FnOnce() -> Option<u32>,
    is_active: impl FnOnce(u32) -> bool,
    fetch_role: impl FnOnce(u32) -> Option<&'static str>,
) -> bool {
    if let Some(uid) = lookup_user() {
        if is_active(uid) {
            if let Some(role) = fetch_role(uid) {
                if role == "admin" {
                    return true;
                }
            }
        }
    }
    false
}
```

**Incorrect fallback (breaks short-circuiting and cannot express binding dependency)**:
- Combining independent calls into `match (a(), b())` evaluates `b()` eagerly even when `a()` fails. Only use tuple `match` when expressions are side-effect-free, cheap, and independent.

## Migration Decision Guide

- **Use `let` chains** only when `edition = "2024"` **and** project MSRV is `>= 1.88.0` (or no MSRV `< 1.88` is supported).
- **When `else` is shared across multiple conditions**: note that nested `if let` duplicates the `else` branch unless you return early, use a helper function, or wrap the chain in a labeled block (`'check: { ... }`).
- **Verification**: Compile the `let`-chain snippet with `rustc --edition 2021` (expect error) vs. `rustc --edition 2024` on `rustc >= 1.88.0` (expect pass), and assert that `fetch_role` is never invoked when `is_active(uid)` returns `false`.
