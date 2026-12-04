# Traits, Method Resolution, `dyn`, GATs, `Any` & DSTs

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when diagnosing orphan-rule errors (`E0117`/`E0210`), surprising method lookup (including `.clone()` and `Box<dyn Any>::type_id()`), `dyn` compatibility failures (`E0038`), HRTB (`for<'a>`) closure inference failures, GAT `where` clauses, or custom `?Sized` DSTs.
- **SSOT Links**:
  - RPIT lifetime capture & `+ use<..>`: [`../edition-2024/rpit-capture.md`](../edition-2024/rpit-capture.md)
  - Trait upcasting (`dyn Sub` -> `dyn Super`, stabilized in 1.86.0): [`../releases/1.85-1.89.md`](../releases/1.85-1.89.md)
- **Official References**:
  - [Rust Reference: Implementations (Orphan Rules)](https://doc.rust-lang.org/reference/items/implementations.html#orphan-rules)
  - [Rust Reference: Method-call Expressions](https://doc.rust-lang.org/reference/expressions/method-call-expr.html)
  - [Rust Reference: Traits (`dyn` Compatibility)](https://doc.rust-lang.org/reference/items/traits.html#dyn-compatibility)
  - [Rust Reference: Required `where` Clauses on GATs](https://doc.rust-lang.org/reference/items/associated-items.html#required-where-clauses-on-generic-associated-types)
  - [`std::any`: Smart Pointers and `dyn Any`](https://doc.rust-lang.org/std/any/index.html#smart-pointers-and-dyn-any)

---

## 1. Coherence, Orphan Rules & No Stable Specialization

- **Exact Rule**: Implementing a **foreign trait** requires at least one **local type** in the impl header, and no **uncovered** type parameter may precede that local type.
- **Fundamental types (`&T`, `&mut T`, `Box<T>`, `Pin<P>`)** do **not** cover a type parameter (`impl ForeignTrait for Box<Local>` is allowed; `impl<T> ForeignTrait for Box<T>` is rejected).
- **Common Misjudgment**: Assuming `impl<T> From<MyType> for T` is allowed because `MyType` is local—it fails (`E0210`) because uncovered `T` appears in `Self` before `MyType` (whereas `impl<T> From<MyType> for Vec<T>` *is* allowed because `Vec` covers `T`).
- **No specialization on stable**: Overlapping blanket impls (e.g., `impl<T> MyTrait for T` and `impl<T: Display> MyTrait for T`) are rejected (`E0119`); a more specific bound does not override a blanket impl.
- **Decision Rule**: Use a local **newtype** (`struct Wrapper<T>(T);`) to implement a foreign trait for a foreign type.

---

## 2. Method Resolution Order (Auto-Ref / Auto-Deref)

- **Exact Rule**: For `receiver.method()`, `rustc` walks the deref chain (`receiver`, `*receiver`, `**receiver`, ...) plus unsized coercions. At **each step `U`**, it checks `U`, then `&U`, then `&mut U`; **within the same candidate receiver type** (e.g. `&U`), inherent methods beat trait methods—note that a trait's `&self` method is checked *before* an inherent `&mut self` method at the same deref step!
- **High-Frequency Traps**:
  - **`(&T).clone()` & `Arc::clone` trap**: Calling `.clone()` on `&String` invokes `String::clone(&self)` and returns `String`, **but** when `T: !Clone`, calling `.clone()` on `&T` silently resolves to `<&T as Clone>::clone` (copying the reference `&T`!). Similarly, `arc.clone()` clones the `Arc` pointer, not the inner `T`—prefer `Arc::clone(&arc)` for clarity.
  - **Multi-trait method ambiguity (`E0034`)**: When two traits in scope define the same method name at the same deref step, disambiguate with UFCS: `<Type as Trait>::method(x)`.

---

## 3. `Box<dyn Any>::type_id()` Smart-Pointer Trap

- **Exact Rule**: Because `Box<dyn Any>: 'static`, `Box<dyn Any>` itself implements `Any`. Per §2, calling `boxed.type_id()` resolves to `<Box<dyn Any> as Any>::type_id`, returning the **container's** `TypeId` instead of the concrete inner type.

```rust
use std::any::{Any, TypeId};

fn any_smart_pointer_demo() {
    let boxed: Box<dyn Any> = Box::new(42_i32);

    // Trap: returns `TypeId::of::<Box<dyn Any>>()`, NOT `i32`!
    assert_eq!(boxed.type_id(), TypeId::of::<Box<dyn Any>>());
    assert_ne!(boxed.type_id(), TypeId::of::<i32>());

    // Correct: dereference to `&dyn Any` first (same for `Arc<dyn Any>` / `Rc<dyn Any>`).
    assert_eq!((&*boxed).type_id(), TypeId::of::<i32>());
}
```

---

## 4. `dyn` Compatibility (Object Safety)

- **Exact Rule**: A trait is `dyn`-compatible only if:
  - All supertraits are also `dyn`-compatible, do not require `Self: Sized`, and do not use `Self` as a type parameter (e.g., `trait Sub: Super<Self>` is not `dyn`-compatible).
  - It has no associated constants, and any Generic Associated Type (GAT) is restricted with `where Self: Sized`.
  - Every method without `where Self: Sized`:
    - Has a supported dispatchable receiver (`&self`, `&mut self`, `self: Box<Self>`, `self: Rc<Self>`, `self: Arc<Self>`, or `self: Pin<P>` where `P` is one of those receiver types).
    - Has **no** type or const generic parameters (lifetime parameters are allowed), is not C-variadic, does not return `impl Trait` (RPITIT), and does not mention `Self` outside the receiver (note: returning `Self::Assoc` *is* dispatchable once the associated type is specified, e.g. `dyn Trait<Assoc = i32>`).
- **Opt-out for individual methods**: Adding `where Self: Sized` to a non-dispatchable method excludes it from the vtable while keeping the trait `dyn`-compatible.

---

## 5. GAT Required `where` Clauses, HRTB & Implied Bounds

### 5.1 GAT Required `where` Clauses
- **Exact Rule**: The compiler requires a GAT declaration's `where` clauses to include the **intersection** of bounds provable at every use site of that GAT within the trait (for example, `where Self: 'a` when every method using `Self::Item<'a>` has `&'a self` or `Self: 'a`).

```rust
trait Lending {
    type Item<'a> where Self: 'a;
    fn get<'a>(&'a self) -> Self::Item<'a>;
}
```

### 5.2 HRTB (`for<'a>`) Closure Inference: Direct Passing vs. `let` Binding
- **Exact Rule**: Passing a closure **directly** into a function expecting `for<'a> Fn(&'a str) -> &'a str` lets `rustc` infer the higher-ranked signature. Binding the closure to a `let` variable **first** often fixes its signature to a single concrete lifetime, causing a later call to fail!

```rust
fn require_hrtb<F: for<'a> Fn(&'a str) -> &'a str>(f: F) -> &'static str { f("ok") }

fn hrtb_closure_demo() {
    // Compiles: expected type flows directly into the closure.
    let _ = require_hrtb(|x| x);

    // Fails: `let f` fixes a single lifetime rather than `for<'a>`!
    // let f = |x: &str| x;
    // let _ = require_hrtb(f);
}
```

- **Fix when storing a closure first**: Pass it through a small funnel helper `fn hrtb<F: for<'a> Fn(&'a str) -> &'a str>(f: F) -> F { f }` to force higher-ranked inference at definition time.

### 5.3 Implied Bounds Do Not Propagate from `struct` to `impl`
- **Exact Rule**: Bounds on `struct Foo<T: Clone>` are **not** implied in `impl<T> Foo<T>`—repeat required bounds on `impl` blocks. Well-formedness bounds from types in a signature (e.g., `&'a T` implies `T: 'a`) *are* implied.

---

## 6. Custom DSTs (`?Sized`)

- **Exact Rule**: A struct may have **at most one** `?Sized` field, which must be its **last field** (`struct Packet<T: ?Sized> { header: u32, payload: T }`). Safe Rust constructs a custom DST only via unsized coercion from a sized instantiation (`Box<Packet<[u8; 4]>>` -> `Box<Packet<[u8]>>`); runtime-sized allocation requires `unsafe` layout + raw-pointer construction.
