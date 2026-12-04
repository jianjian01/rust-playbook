# Numeric Semantics: Overflow, Casts, Shifts & Floating-Point Order

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when deciding between `as` casts, `TryFrom`, `checked_*`/`wrapping_*`/`saturating_*`, diagnosing release-vs-debug overflow differences, signed division/remainder, bit-shift masking, or floating-point `NaN`/`-0.0`/`total_cmp` behavior.
- **Official References**:
  - [Rust Reference: Operator Expressions (Overflow & Type Casts)](https://doc.rust-lang.org/reference/expressions/operator-expr.html)
  - [`f64::total_cmp` (IEEE 754-2008 `totalOrder`)](https://doc.rust-lang.org/std/primitive.f64.html#method.total_cmp)
  - [`i32::rem_euclid`](https://doc.rust-lang.org/std/primitive.i32.html#method.rem_euclid)

---

## 1. Integer Overflow, `overflow-checks` & Mandatory Panics

- **Exact Rule**:
  - With `overflow-checks = true` (default in `dev`/debug builds): `+`, `-`, `*`, unary `-`, and out-of-range shifts **panic** on overflow.
  - With `overflow-checks = false` (default in `release` builds): `+`, `-`, `*`, and unary `-` **wrap** in two's complement—**never UB**, but silently wraps!
  - **Mandatory panic exceptions (panic EVEN when `overflow-checks = false`)**:
    1. Division/remainder by zero (`x / 0`, `x % 0`).
    2. Signed minimum divided/modded by `-1`: **`i32::MIN / -1`** and **`i32::MIN % -1`** always panic regardless of optimization profile (prevents hardware `SIGFPE`).
- **Bit-Shift Trap (`<<`, `>>`)**: Shifting by `>= T::BITS` (e.g., `1u32 << 32`) panics with `overflow-checks = true`, and **masks the shift count modulo `T::BITS`** (`1u32 << 32 == 1u32`, NOT `0`!) when `overflow-checks = false`. Use `checked_shl`/`checked_shr` (or `unbounded_shl`/`unbounded_shr` if you want `0`) when shift counts can reach bit width.

```rust
fn shift_and_div_semantics() {
    // Regardless of `overflow-checks`:
    assert_eq!(1u32.wrapping_shl(32), 1);       // masks shift by 32 -> 0, NOT 0u32!
    assert_eq!(1u32.checked_shl(32), None);
    assert_eq!(i8::MIN.checked_div(-1), None);  // plain `i8::MIN / -1` panics even in release!
}
```

---

## 2. Explicit Conversions: `as` vs. `TryFrom` vs. `checked_*`/`wrapping_*`/`saturating_*`

Decide **truncate, reject, saturate, or wrap** explicitly before writing code:

| Operation | Integer -> Integer | Float -> Integer | Behavior on Out-of-Range |
|---|---|---|---|
| `x as Dst` | Silent truncation (narrowing) / sign- or zero-extension (widening) / bit reinterpret (sign flip) | **Saturating** since Rust 1.45 (`NaN -> 0`, `> MAX -> MAX`, `< MIN -> MIN`, never UB) | Silent loss of value; never returns an error |
| `Dst::try_from(x)` | Exact value preservation | Not implemented for floats | Returns `Err(TryFromIntError)` if out of range |
| `checked_*` | Exact arithmetic | — | Returns `None` on overflow/div-by-zero |
| `wrapping_*` | Two's-complement wrap | — | Identical in debug and release |
| `saturating_*` | Clamps to `MIN`/`MAX` | — | Identical in debug and release |

- **Common Misjudgment**: Assuming `(-1_i32) as u32` fails or saturates to `0`—it silently reinterprets bits to `u32::MAX` (`4294967295`). Use `u32::try_from(x)` to reject negatives or `x.max(0) as u32` to clamp.

---

## 3. Signed Remainder (`%`) vs. Euclidean Remainder (`rem_euclid`)

- **Exact Rule**: Rust's `%` operator is **truncated remainder** (the result takes the sign of the **dividend**): `(-7_i32) % 4 == -3`.
- **When you need a non-negative modulo (`0..divisor`)** (e.g., ring-buffer index wrapping): use `rem_euclid` (`(-7_i32).rem_euclid(4) == 1`).

---

## 4. Floating-Point `NaN`, `-0.0`, `partial_cmp` vs. `total_cmp`

- **Exact Rules**:
  - `NaN != NaN`: all `<`, `<=`, `>`, `>=`, `==` comparisons with `NaN` return `false`; `partial_cmp` returns `None`.
  - Under `PartialEq`/`PartialOrd`, **`-0.0 == +0.0`** (`partial_cmp` returns `Some(Ordering::Equal)`).
  - **`f32::total_cmp` / `f64::total_cmp`** (IEEE 754-2008 `totalOrder`): defines a total order over all bit patterns (`-NaN < -inf < ... < -0.0 < +0.0 < ... < +inf < +NaN`). Note that **`(-0.0_f64).total_cmp(&0.0)` is `Ordering::Less`**, not `Equal`!
- **Decision Rule**: Use `slice.sort_by(f64::total_cmp)` instead of `.partial_cmp(b).unwrap()` (which panics on `NaN`) when sorting floats—and normalize `-0.0` (`if x == 0.0 { 0.0 } else { x }`) if signed zeros must be treated as equal.
