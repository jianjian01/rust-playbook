# Trait Extension Rights, `dyn` Dispatch & Async Traits

Use this guide when designing or evolving `pub trait` definitions, deciding open vs. sealed extension rights, preserving `dyn` compatibility, adding blanket impls, or exposing `async fn` / RPITIT in public traits. For internal concrete-vs-trait refactoring trade-offs, hand off to the **`rust-refactoring`** skill (when installed, see its abstraction-detox playbook); if installed standalone, default B0/B1 internals to concrete types or closed enums unless a real polymorphic boundary exists.

## 1. Decide Extension Rights Before First Release

| Trait Role | Who Implements It | SemVer & Evolution Rules |
|---|---|---|
| **Concrete / `enum`** (no `pub trait`) | Crate only | Default when callers do not need polymorphism; never publish a `pub trait` solely to mock tests |
| **Sealed `pub trait`** (`pub trait Foo: private::Sealed`) | Crate only (callers only *use* or bound on it) | Prevents downstream *impls* (adding required items does not break external impls), **but adding items is still possibly-breaking for callers** via method ambiguity (`E0034`), inference, or `dyn` loss; **sealing an already-open trait is a major break** |
| **Open `pub trait`** | Downstream crates | Adding required methods, associated types, or supertraits is **major**; document extension invariants explicitly |

**Associated type vs. generic parameter:** Use an associated type (`type Output`) when each `Self` has one natural mapping (cleaner bounds, better type inference). Use a generic parameter (`trait Convert<T>`) only when one type legitimately needs multiple impls for different `T`.

## 2. Plausible Wrong Turn: "Default Methods & Blanket Impls Are Always Safe"

Three "additive" trait edits silently break downstream crates:
1. **Breaking `dyn` compatibility (`E0038`)**: Adding a dispatchable method with type/const generics, returning `Self`, or using RPITIT/`async fn` without `where Self: Sized` makes `&dyn Trait` / `Box<dyn Trait>` fail to compile. (Methods generic only over lifetimes, or gated with `where Self: Sized`, remain `dyn`-compatible. Note: trait upcasting `&dyn Sub -> &dyn Super` stabilized in **Rust 1.86**, so MSRV 1.85 crates cannot rely on it.)
2. **Method ambiguity (`E0034`)**: Adding even a *defaulted* method—even on a **sealed** trait—can collide with another trait's method in scope at downstream call sites (`E0034: multiple applicable items in scope`).
3. **Coherence / orphan conflicts (`E0119`)**: Adding a blanket impl (`impl<T: Foo> Bar for T`) breaks downstream crates that already wrote `impl Bar for MyType` where `MyType: Foo`.

When extending a `dyn`-compatible trait with generic convenience methods, gate them with `where Self: Sized` and avoid unnecessary `'static` bounds:

```rust
pub trait Sink {
    fn write_bytes(&mut self, data: &[u8]);

    // Safe on a `dyn`-compatible trait because `Self: Sized` excludes it from the vtable.
    fn write_all_from<I, B>(&mut self, chunks: I)
    where
        Self: Sized,
        I: IntoIterator<Item = B>,
        B: AsRef<[u8]>,
    {
        for chunk in chunks {
            self.write_bytes(chunk.as_ref());
        }
    }
}

struct Buf(Vec<u8>);
impl Sink for Buf {
    fn write_bytes(&mut self, data: &[u8]) { self.0.extend_from_slice(data); }
}

let local = String::from("cd");
let mut buf = Buf(Vec::new());
buf.write_all_from([b"ab".as_slice(), local.as_bytes()]); // Works with non-'static borrows
let dyn_sink: &mut dyn Sink = &mut buf; // Preserves `dyn` compatibility
dyn_sink.write_bytes(b"!");
assert_eq!(buf.0, b"abcd!");
```

Contrast—omitting `where Self: Sized` on a type-generic method breaks `dyn` dispatch (`E0038`; stable `rustdoc` checks compilation failure without asserting the trailing error code):

```rust,compile_fail,E0038
pub trait Sink {
    fn write_bytes(&mut self, data: &[u8]);
    fn write_all_from<I, B>(&mut self, chunks: I)
    where
        I: IntoIterator<Item = B>,
        B: AsRef<[u8]>;
}

fn use_dyn(_: &mut dyn Sink) {} // E0038: the trait `Sink` is not dyn compatible
```

## 3. `async fn` in Traits & RPITIT `Send` Contracts

`async fn` in a `pub trait` desugars to RPITIT with **no `Send` bound on the returned future**—even if the trait itself has `Self: Send + Sync`. Concrete callers may see a `Send` future, while generic callers (`fn run<F: Fetch>`) fail with `E0277` unless the trait declares `+ Send`:

```rust
use core::future::{Future, ready};

pub trait Fetch: Send + Sync {
    // `+ Send` lets generic callers move the future across threads (e.g., scoped spawners).
    // Unscoped `'static` spawning (like `tokio::spawn`) additionally requires a `'static` future.
    fn fetch(&self) -> impl Future<Output = u8> + Send;
}

struct ConstFetch(u8);
impl Fetch for ConstFetch {
    fn fetch(&self) -> impl Future<Output = u8> + Send { ready(self.0) }
}

fn assert_generic_send<F: Fetch>(source: &F) {
    fn require_send<T: Send>(_: T) {}
    require_send(source.fetch()); // Fails with E0277 if trait used bare `async fn`
}

assert_generic_send(&ConstFetch(7));
```

- **Strengthening** a published trait return with `+ Send` is **major** for implementors (rejects `!Send` impls).
- **Relaxing** `+ Send` is **major** for generic callers (breaks multi-threaded executors).
- Decide `Send`, `dyn` compatibility (dispatchable RPITIT is not `dyn`-compatible unless gated with `where Self: Sized`), and capture (`+ use<Self, ...>` requires Rust **1.87+**) before publishing.

## 4. Verification Gate

- **Open trait**: test an external downstream `impl` plus a generic caller (`fn f<T: Trait>`) verifying method calls and `Send` futures.
- **Sealed trait**: verify external `impl` is rejected in an **isolated downstream crate fixture** (not just a sibling module) with a positive baseline check so it cannot pass for unrelated errors.
- **`dyn`-compatible trait**: keep a `fn _assert_dyn(_: &dyn MyTrait) {}` check in tests so no future method silently breaks vtable generation.
