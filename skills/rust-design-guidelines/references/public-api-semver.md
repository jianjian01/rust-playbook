# Public API Evolution & SemVer Commitments

Use this guide when adding, modifying, moving, or deprecating externally reachable (**B2**) `pub` types, fields, enum variants, constructors, builders, or re-export paths. For RPIT capture and auto-traits, see `opaque-returns-and-auto-traits.md`; for trait evolution and coherence, see `trait-extension-and-dispatch.md`.

## 1. SemVer Classification & Subtle Breakage Traps

Follow [Cargo SemVer Compatibility](https://doc.rust-lang.org/cargo/reference/semver.html) (and respect the crate's `0.x` vs. `1.x` policy). Remember that **`#[non_exhaustive]` has no effect inside the defining crate**—its protection and breakage only appear in downstream crates.

| Public API Change | Typical Impact | Safe Evolution Rule |
|---|---|---|
| Adding a variant to an exhaustive `pub enum` | **Major** (`E0004` on downstream exhaustive `match`) | Safe for source compat only if the enum was already `#[non_exhaustive]` (subject to layout/ABI) |
| Adding a field to a `pub enum` variant | **Major** (breaks construction/destructuring) | Enum-level `#[non_exhaustive]` does *not* cover variants; annotate the variant itself before release |
| Adding a field to a struct or tuple struct **with no private fields** (or shifting `pub` tuple indices) | **Major** (`E0639` / destructuring) | Keep fields private + constructors/builders, or mark `#[non_exhaustive]` *before* first release; adding a private field to an already-private-field struct is generally non-breaking |
| Adding `#[non_exhaustive]` to an *already released* enum, variant, or struct **with no private fields** | **Major** (`E0004` enum, `E0638` struct pattern, `E0639` struct literal) | Decide before v1; adding `#[non_exhaustive]` to a struct that already has private fields is not by itself breaking |
| Moving or renaming a `pub` type/module | **Major** if old path is removed | Keep a deprecated `pub type` alias (verified below; note: type aliases do not preserve tuple/unit struct constructor paths, so check caller usage) |
| Removing or changing `#[doc(hidden)] pub` helpers still referenced by published macro expansions | **Major** (macros expand in downstream crates; synchronized macro + helper renames only break direct callers) | Treat macro-referenced `#[doc(hidden)]` items as versioned internal ABI |
| Adding a new `pub` item or inherent method | **Minor / Possibly-breaking** (glob imports, method/inference ambiguity) | Avoid colliding with common std/trait method names; verify representative downstream callers |
| Tightening accepted inputs or widening panics | **Major (`behavior`)** (zero signature diff) | Preserve prior accepted inputs or ship behind a new entry point / major version |

## 2. Plausible Wrong Turn: `#[deprecated] pub use` Emits No Warning

Two common migration traps look harmless in a PR diff:
1. Adding `#[non_exhaustive]` to a published `enum` or all-`pub` struct—internal tests still compile, while downstream crates fail (`E0004` / `E0638` / `E0639`).
2. Writing `#[deprecated] pub use new::Client;`—current `rustc` does **not** emit a deprecation warning on re-exported items (`rust-lang/rust#142436`). For ordinary named structs/enums, a deprecated `pub type` alias preserves the **exact same nominal type** *and* triggers deprecation diagnostics:

```rust
use core::any::TypeId;

pub mod v2 {
    #[derive(Debug, Clone, PartialEq, Eq)]
    pub struct Client {
        endpoint: String,
    }

    impl Client {
        pub fn new(endpoint: impl Into<String>) -> Self {
            Self { endpoint: endpoint.into() }
        }
        pub fn endpoint(&self) -> &str { &self.endpoint }
    }
}

pub mod legacy {
    #[deprecated(note = "use `v2::Client` instead")]
    pub type Client = super::v2::Client;
}

fn main() {
    #[expect(deprecated, reason = "verifies deprecated alias actually warns")]
    let old: legacy::Client = legacy::Client::new("https://example.invalid");
    let new: v2::Client = old; // Exact same nominal type across old and new paths
    assert_eq!(new.endpoint(), "https://example.invalid");
    #[expect(deprecated, reason = "verifies deprecated alias actually warns")]
    assert_eq!(TypeId::of::<legacy::Client>(), TypeId::of::<v2::Client>());
}
```

## 3. Validated Constructors, Configs, and Builders

Choose the lightest construction API that protects invariants and expected evolution—do not default to builders or typestate for every struct:

| Shape | Use When | Evolution Trap to Avoid |
|---|---|---|
| Direct function args | <= 3 stable parameters, clear order | Positional booleans or ambiguous same-type args |
| `pub`-field config struct | Plain data bag unlikely to add invariants | Cannot add fields later without breaking literals unless `#[non_exhaustive]` from day 1 |
| Private fields + validated constructor | Domain invariants must hold (`Port`, `NonEmpty`) | Exposing `pub` fields bypasses validation permanently |
| Private config + simple Builder | Many optional knobs or future fields expected | Don't duplicate public fields on both Config and Builder |
| Public typestate (`Builder<S>`) | Compile-time rejection of missing required fields is a hard requirement | Locks state types & call order into SemVer; painful when adding runtime-optional knobs |

**Builder design traps that lock callers:**
- **`build(self)` vs. `build(&self)`**: Decide upfront whether callers reuse a builder as a template. `&mut self -> &mut Self` setters + `build(&self)` support reuse cleanly; consuming `self -> Self` avoids `Clone` when moving owned resources.
- **Generic `Option<T>` inference failure**: `fn header<T: Into<String>>(&mut self, v: Option<T>)` makes `b.header(None)` fail type inference. Use a concrete `Option<String>` or pair `header(impl Into<String>)` with `clear_header()`.

```rust
#[derive(Debug, PartialEq, Eq)]
pub enum ConfigError { MissingHost, EmptyHost }

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ClientConfig {
    host: String,
    user_agent: Option<String>,
    retries: u8,
}

#[derive(Default)]
pub struct ClientConfigBuilder {
    host: Option<String>,
    user_agent: Option<String>,
    retries: u8,
}

impl ClientConfigBuilder {
    pub fn host(&mut self, host: impl Into<String>) -> &mut Self {
        self.host = Some(host.into());
        self
    }
    pub fn user_agent(&mut self, ua: impl Into<String>) -> &mut Self {
        self.user_agent = Some(ua.into());
        self
    }
    pub fn clear_user_agent(&mut self) -> &mut Self {
        self.user_agent = None;
        self
    }
    pub fn retries(&mut self, n: u8) -> &mut Self {
        self.retries = n;
        self
    }
    pub fn build(&self) -> Result<ClientConfig, ConfigError> {
        let host = self.host.as_deref().ok_or(ConfigError::MissingHost)?;
        if host.trim().is_empty() {
            return Err(ConfigError::EmptyHost);
        }
        Ok(ClientConfig { host: host.to_owned(), user_agent: self.user_agent.clone(), retries: self.retries })
    }
}

let mut b = ClientConfigBuilder::default();
assert_eq!(b.build(), Err(ConfigError::MissingHost));
b.host("   ");
assert_eq!(b.build(), Err(ConfigError::EmptyHost));
b.host("api.example.invalid").user_agent("demo/1").retries(2);
let first = b.build().unwrap();
b.clear_user_agent(); // No `None::<String>` turbofish needed
let second = b.build().unwrap();
assert_eq!(first.user_agent.as_deref(), Some("demo/1"));
assert_eq!(second.user_agent, None);
```

## 4. Verification Gate

- Run `cargo semver-checks -p <pkg> --baseline-version <old>` across supported targets and feature sets if installed locally (never download or `cargo install` missing tools; record as `Unverified (missing tool)` if absent).
- Because `#[non_exhaustive]`, privacy, and glob-import/ambiguity rules behave differently inside the defining crate, verify B2 changes with an external downstream test (an integration test in `tests/*.rs`, or a separate temporary crate when testing feature unification or `.crate` packaging) covering old paths, struct literals, exhaustive `match`, and builder call sites.
