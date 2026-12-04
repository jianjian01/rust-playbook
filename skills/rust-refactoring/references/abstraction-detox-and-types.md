# Abstraction Detox & Type-Modeling Refactoring

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Load when collapsing single-impl mock traits, untangling generic/`where`-clause archaeology, choosing concrete vs. `enum` vs. `dyn Trait` vs. generics, curbing monomorphization bloat, or fixing boolean blindness / primitive obsession.
- **Boundary**: For `dyn` compatibility, coherence, HRTB, and GAT rules, see L1 [traits-and-dispatch.md](../../rust-reference/references/semantics/traits-and-dispatch.md). If removing or changing a `pub` trait or generic bound, hand off to L3 [`rust-design-guidelines`](../../rust-design-guidelines/SKILL.md).

---

## 1. Deleting Premature Abstractions: Concrete vs. `enum` vs. `dyn` vs. Generics

- **Trigger & Root Trace**: Traits with **one production implementation** (plus one test mock), `Box<dyn Trait>` wrapping 2–4 fixed internal variants, or `<S, C, M>` generic context parameters threaded through half a crate. Trace whether the variation is genuinely **open** to external callers, **closed** inside the crate, or **nonexistent**.
- **Do-Nothing Gate**: Keep generics on a measured hot inner loop where inlining matters, and keep a trait when downstream crates or runtime plugins must supply new implementations.
- **Plausible Wrong Turn**: Debating generics vs. `Box<dyn Trait>` without asking whether polymorphism is needed at all. Deleting an unnecessary trait improves compiler diagnostics, compile time, and later refactors.

| Form | Best When | Cost / Hazard |
|---|---|---|
| Concrete struct / `fn` | 1 real implementation (no open extension) | Requires refactor later only if a 2nd real impl appears |
| Closed `enum` | Fixed internal set of variants (2–6) | Exhaustive `match`, zero heap/vtable; all variants pay largest variant size |
| `&dyn Trait` / `Box<dyn Trait>` | Open set, heterogeneous collections, or compile-time/binary-size boundary | Dynamic dispatch; must satisfy `dyn` compatibility |
| Generics `<T: Trait>` | Open set + hot-path inlining / static specialization | Monomorphization bloat, viral `where` bounds, slower builds |

```rust
// Refactor: replace a 2-impl internal `Box<dyn Notifier>` with a closed enum.
pub enum Notifier {
    Prefixed { prefix: String, out: Vec<String> },
    Plain(Vec<String>),
}

impl Notifier {
    pub fn send(&mut self, msg: &str) {
        match self {
            Self::Prefixed { prefix, out } => out.push(format!("{prefix}: {msg}")),
            Self::Plain(out) => out.push(msg.to_owned()),
        }
    }
}

let mut a = Notifier::Prefixed { prefix: "ops".into(), out: Vec::new() };
a.send("deployed");
assert!(matches!(a, Notifier::Prefixed { ref out, .. } if out == &["ops: deployed"]));

let mut b = Notifier::Plain(Vec::new());
b.send("deployed");
assert!(matches!(b, Notifier::Plain(ref out) if out == &["deployed"]));
```

- **Failure to Provoke**: Verify no `#[cfg(...)]` or downstream feature expects a trait impl before deleting it; if it is `pub`, route to L3 first.

---

## 2. Monomorphization Bloat & Generic Signature Ergonomics

- **Trigger & Root Trace**: Large generic functions like `fn load_config<P: AsRef<Path>>(p: P)` duplicating LLVM IR for `&str`, `String`, `&Path`, and `PathBuf`—or private helpers using `impl Into<String>` / `impl AsRef<str>` that break caller type inference.
- **Do-Nothing Gate**: For private helpers called with one concrete type, just take `&Path` / `&str` / `&[T]` directly—skip the generic parameter entirely.
- **Plausible Wrong Turn**: Making every internal function generic over `impl AsRef<str>` "for ergonomics." It degrades type inference (e.g., `foo(Default::default())` fails) and bloats compile times.
- **First Bounded Patch**: When a public or widely called entry point benefits from `impl AsRef<Path>`, make it a **1-line generic shim** delegating to a non-generic inner function:

```rust
use std::path::Path;

pub fn has_toml_ext(path: impl AsRef<Path>) -> bool {
    has_toml_ext_inner(path.as_ref()) // Generic shim stays 1 line
}

fn has_toml_ext_inner(path: &Path) -> bool {
    path.extension().and_then(|e| e.to_str()) == Some("toml")
}

assert!(has_toml_ext("Cargo.toml"));
assert!(has_toml_ext(std::path::PathBuf::from("app.toml")));
```

- **Failure to Provoke**: Compile representative callers passing `&str`, `String`, and `PathBuf` (or check compile-time / `cargo llvm-lines` impact if optimizing build time; see [testability-and-build-health.md](testability-and-build-health.md)).

---

## 3. Boolean Blindness & Primitive Obsession: The Complexity Ladder

- **Trigger & Root Trace**: Call sites like `connect("db", 5432, true, false, true)` or functions taking `(user_id: u64, org_id: u64)` where swapping arguments compiles silently.
- **Do-Nothing Gate**: Stop at the **lowest rung** that eliminates the bug. Do **not** build a generic Typestate machine (`Conn<Auth, Tls>`) when values must live in a homogeneous `Vec` or transition dynamically at runtime—use a runtime `enum` state machine instead ([state-machines-and-recovery.md](state-machines-and-recovery.md)).
- **Plausible Wrong Turn**: Jumping straight from `bool` flags to Typestate + Builder macros, multiplying types and making storage/error messages worse.

```rust
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct UserId(pub u64);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct OrgId(pub u64);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TlsMode { Plain, Required }

pub fn authorize(user: UserId, org: OrgId, tls: TlsMode) -> bool {
    user.0 > 0 && org.0 > 0 && tls == TlsMode::Required
}

assert!(authorize(UserId(7), OrgId(42), TlsMode::Required));
// Swapping `OrgId` and `UserId` is now a compile error instead of a silent security bug.
```

- **Failure to Provoke**: Verify existing call sites read cleanly without boilerplate; for newtypes that wrap validated invariants (e.g., non-empty ID), keep the inner field private and validate in a constructor.

---

## 4. Avoiding Single-Impl "Mock Trait" Explosion

- **Trigger & Root Trace**: Introducing `trait Clock`, `trait Repo`, or `trait HttpClient` solely to mock them in unit tests, forcing `<C: Clock, R: Repo>` generics across production structs.
- **Plausible Wrong Turn**: Turning concrete domain services into generic trait-bound shells just to stub `SystemTime::now()` or a 1-line I/O call.
- **First Bounded Patch**: Push I/O and nondeterminism to the edge—pass **plain data** (`now_unix_secs: u64`) or a tiny function/closure into pure decision functions instead of inventing a trait hierarchy (see [testability-and-build-health.md](testability-and-build-health.md)).
