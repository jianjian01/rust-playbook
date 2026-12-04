# Opaque Returns, Auto-Traits & Generic Bounds

Use this guide when exposing `-> impl Trait` (RPIT / RPITIT), changing private fields of `pub` types, migrating public APIs to Edition 2024, or editing generic/supertrait bounds. For trait extension and `async fn` in traits, see `trait-extension-and-dispatch.md`.

## 1. RPIT Lifetime Capture Is a SemVer Commitment

In **Edition 2024**, free-function and inherent-method `-> impl Trait` captures **all** in-scope generic parameters (including lifetimes) by default. In `+ use<...>`, lifetimes must appear before type/const parameters, and all in-scope type/const parameters (including `Self` in traits) must be listed.

| Situation | SemVer & Evolution Impact | Design Rule |
|---|---|---|
| Migrating an existing `-> impl Trait` to Edition 2024 | **Major break** (e.g., `E0505`) if callers previously dropped an input before consuming the return value | Add `+ use<...>` to preserve pre-2024 non-capture, or verify no caller relies on dropping inputs early |
| Adding `+ use<>` to a *new* public API | **Irreversible promise** that future implementations can never borrow the omitted input | Use `+ use<...>` only when outliving the input is a real caller requirement |
| Tightening capture (adding a parameter to `use<...>`) | **Major break** | Treat capture lists like lifetime bounds in the public signature |
| Precise capture in trait methods (RPITIT) | Requires **Rust 1.87+** (`+ use<Self, ...>` must list trait type/const params including `Self`) | If MSRV is **1.85**, use a named associated type or GAT when trait-level capture control is needed |

Free-function/inherent `+ use<...>` stabilized in **Rust 1.82**; RPITIT `+ use<...>` in **Rust 1.87** (consult `rust-reference` for exact syntax rules).

## 2. Plausible Wrong Turn: "The Signature Didn't Change, So It's Compatible"

Auto-traits (`Send`, `Sync`, `Unpin`) leak through both **private fields of `pub` structs** and **hidden types behind `-> impl Trait`**. Swapping a private `Arc` for `Rc`—or replacing a hidden iterator with one capturing `Rc`—keeps the public signature byte-for-byte identical while breaking downstream callers with `E0277`.

Lock both **non-capture** and **auto-trait** commitments explicitly as caller-side tests:

```rust
pub fn rows(_tag: &str) -> impl Iterator<Item = u8> + use<> {
    [1, 2].into_iter()
}

fn assert_send<T: Send>(_: &T) {}

let tag = String::from("trace");
let iter = rows(&tag);
drop(tag); // Fails with E0505 if `+ use<>` is removed under Edition 2024
assert_send(&iter); // Fails with E0277 if hidden type captures `Rc`
assert_eq!(iter.sum::<u8>(), 3);
```

Contrast—without `+ use<>` under `--edition=2024`, `rows` implicitly captures `_tag`'s lifetime, so dropping `tag` while `iter` is live fails to compile (`E0505`; note: stable `rustdoc` checks compilation failure without asserting the trailing error code):

```rust,compile_fail,E0505
pub fn rows(_tag: &str) -> impl Iterator<Item = u8> {
    [1, 2].into_iter()
}

let tag = String::from("trace");
let iter = rows(&tag);
drop(tag); // E0505: cannot move out of `tag` because it is borrowed
assert_eq!(iter.sum::<u8>(), 3);
```

## 3. Generic Bounds & Implied-Bound Traps

Where you place bounds—and whether you tighten or remove them—directly affects downstream compatibility:

| Bound Change | Typical Impact | Design Rule |
|---|---|---|
| Putting `T: Clone` on `pub struct Repo<T: Clone>` | **Viral tax** on every type mention, even methods not needing `Clone` | Put bounds on `impl` blocks or methods unless struct layout or `Drop` requires them |
| Adding a bound (`T: Send` or `'static`) to a `pub` fn/type | **Major break** | Verify borrowed, non-`'static` callers still compile; never slap `'static` to silence a borrow error |
| Removing a bound on a free fn / inherent method | Usually **minor** | Broadens accepted callers |
| Removing a **supertrait** or **associated-type bound** | **Major / Possibly-breaking** | Generic callers (`fn f<T: Service>`) legally rely on implied bounds; test generic consumers before relaxing |

Lock expected auto-traits and verify that type definitions do not impose unnecessary `Clone` or `'static` bounds:

```rust
pub struct Client {
    endpoint: String,
}

pub struct View<T>(T);
impl<T: Clone> View<T> {
    pub fn duplicate(&self) -> T { self.0.clone() }
}

struct NonCloneBorrowed<'a>(&'a str);

fn assert_auto_traits<T: Send + Sync + Unpin>() {}
assert_auto_traits::<Client>();

// Proves `View<T>` neither forces `T: Clone` nor `T: 'static` at the type level.
let local = String::from("borrowed");
let _non_clone: View<NonCloneBorrowed<'_>> = View(NonCloneBorrowed(&local));
let cloned: View<&str> = View(local.as_str());
assert_eq!(cloned.duplicate(), "borrowed");
```

**Intentional `!Send` / `!Sync`:** If a public type is *not* meant to promise thread-safety, opt out explicitly rather than relying on current fields:
- `PhantomData<*const ()>` opts out of **both `Send` and `Sync`**.
- `PhantomData<Cell<()>>` opts out of **`Sync` only** (the type remains `Send` if its other fields are `Send`).
Never add `unsafe impl Send`/`Sync` merely to satisfy an auto-trait test.

## 4. Verification Gate

- Keep a dedicated `auto_trait_contract` test asserting `Send`/`Sync`/`Unpin` on every B2 type and opaque return that promises them.
- For intentionally non-`Send`/`Sync` types, guard against accidental leaks with a negative assertion (`static_assertions::assert_not_impl_any!` as dev-dep) or a UI test asserting the exact error code (`E0277`), since plain `compile_fail` can pass for unrelated errors.
- Run `cargo semver-checks` (if installed locally; never install/download missing tools—record as `Unverified` if absent) **plus** caller-side tests covering early input `drop(...)` and generic consumers relying on implied bounds.
