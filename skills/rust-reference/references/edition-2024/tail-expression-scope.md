# Tail Expression Temporary Scope

- **Applicability**: Any block (function body, `{ ... }` block, match arm block) ending in a **tail expression** (an expression without a trailing `;`) that constructs temporaries—both when local variables exist in the block and when an outer expression borrows from the block's tail temporary. (Standard temporary lifetime extension rules still apply where eligible, e.g., returning a direct reference to a promoted/extended temporary expression.)
- **Key Difference**: In Edition 2024, non-extended temporaries created in a block's tail expression are dropped at the end of the block **before** the block's local variables (and do not stay alive into an enclosing expression outside the block). In Edition 2021, local variables were dropped **before** tail-expression temporaries.
- **Behavior to Preserve**: Borrow-check validity and observable `Drop` ordering between locals and tail-expression temporaries.
- **Official Reference**: [Rust Edition Guide: Tail expression temporary scope](https://doc.rust-lang.org/edition-guide/rust-2024/temporary-tail-expr-scope.html)

## Classification

- **Both a borrow-check change and a runtime `Drop`-order change** in Edition 2024 (`rustc >= 1.85.0`).
- Affects **both directions**: some code that failed in 2021 now compiles in 2024, and some code that compiled in 2021 now fails in 2024.

## Direction 1: Fails in 2021 -> Compiles in 2024

- **Data owner**: Local variable `cell` (`RefCell<i32>`).
- **Borrower**: Tail-expression temporary `Ref<'_, i32>` returned by `cell.borrow()`.

```rust
use std::cell::RefCell;

fn local_owner_tail_borrower() -> i32 {
    let cell = RefCell::new(42);
    *cell.borrow() // tail expression creates temporary `Ref` borrowing `cell`
}
```

- **Edition 2021**: **Compile error (`E0597`)** — `cell` does not live long enough, because local `cell` drops before the tail temporary `Ref`.
- **Edition 2024**: **Compiles** — tail temporary `Ref` drops first, releasing the borrow before `cell` drops.

## Direction 2: Compiles in 2021 -> Fails in 2024

- **Data owner**: Tail-expression temporary `String::from("temp")`.
- **Borrower**: Local variable `slot` (`Option<DropRef<'_>>`), whose `Drop` impl may access the borrowed `&str`.

```rust
struct DropRef<'a>(&'a str);
impl Drop for DropRef<'_> {
    fn drop(&mut self) {
        let _ = self.0.len();
    }
}

fn tail_owner_local_borrower() {
    let mut slot: Option<DropRef<'_>> = None;
    // Tail expression: temporary `String` is owned by the tail expr; `slot` borrows it.
    slot = Some(DropRef(&String::from("temp")))
}
```

- **Edition 2021**: **Compiles** — local `slot` drops *before* the tail temporary `String`, so `DropRef::drop` sees valid data.
- **Edition 2024**: **Compile error (`E0716`)** — `temporary value dropped while borrowed`, because the tail temporary `String` drops *before* local `slot` runs `DropRef::drop`.

### Making Direction 2 Work on Both Editions

Bind the owned value to a `let` declared **before** `slot` so `slot` drops before `owned` in both editions:

```rust
struct DropRef<'a>(&'a str);
impl Drop for DropRef<'_> {
    fn drop(&mut self) {
        let _ = self.0.len();
    }
}

fn tail_owner_local_borrower_fixed() {
    let owned = String::from("temp");
    let mut slot: Option<DropRef<'_>> = None;
    slot = Some(DropRef(&owned));
}
```

> Note: Simply adding a trailing `;` to `slot = Some(DropRef(&String::from("temp")));` does **not** fix this—the semicolon drops the temporary `String` at the end of the statement while `slot` still lives until block exit, triggering `E0716` in **both** Edition 2021 and Edition 2024.

## Migration Decision Guide

- **If migrating to 2024 triggers `E0716` / `E0597` on a tail expression**:
  1. Identify the data owner and the borrower: if a local variable borrows a temporary created in the tail expression, hoist the temporary to a `let` declared **before** the borrowing local.
  2. If a non-unit tail expression depends on a specific drop order relative to locals, bind the result (`let res = ...; res`) or explicitly `drop(...)` locals in the intended order.
- **If observable `Drop` side effects matter** (e.g., lock guards or tracing spans in a tail expression vs. block locals): make drop order explicit with `let` bindings or inner `{ ... }` blocks rather than relying on edition-specific tail rules.
- **Verification**: Compile both Direction 1 and Direction 2 with `rustc --edition 2021` vs. `rustc --edition 2024` (same toolchain `>= 1.85.0`) and confirm `E0597` (Direction 1, 2021) and `E0716` (Direction 2, 2024).
