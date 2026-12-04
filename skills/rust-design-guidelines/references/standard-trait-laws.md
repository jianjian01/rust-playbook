# Standard Trait Laws & Evolution Debt

Use this guide when implementing standard library traits (`Copy`, `Default`, `Eq`, `Hash`, `Ord`, `Borrow`, `AsRef`, `Deref`, `From`, `TryFrom`, `Display`, `Debug`) on public types. Do not treat trait coverage as a mechanical `#[derive(...)]` checklist—each trait signs a semantic contract with generic callers and constrains future evolution.

> **Soundness boundary:** Violating safe trait laws (`Eq`/`Hash`/`Ord`/`Borrow`) causes logic bugs (lost map entries, broken sorting), not UB on its own. Conversely, `unsafe` code must **never** assume arbitrary safe trait impls obey these laws (see `unsafe-soundness-contracts.md`).

## 1. Trait Prerequisites & Irreversible Debt

| Trait | Semantic Law / Prerequisite | Irreversible Risk / Misuse |
|---|---|---|
| `Copy` | Bitwise-copyable value; never owns exclusive resources or needs `Drop` (*convention*: usually small; evaluate copy cost for large types) | Removing `Copy` later is a **major break**; blocks adding `String`/`Vec`/handles |
| `Default` | Default value must satisfy all type invariants | Deriving `Default` when field defaults produce an invalid state (e.g., port `0`) |
| `Eq` + `Hash` | `a == b` implies `hash(a) == hash(b)` (stable while stored in a map/set); delimit variable-length inputs to avoid prefix collisions | Hashing extra fields or interior-mutable state breaks `HashMap`/`HashSet` lookups |
| `Ord` + `Eq` | `a.cmp(b) == Equal` iff `a == b` (and `PartialOrd` agrees with `Ord`) | Comparing a subset of fields in `Ord` breaks `BTreeMap`/`BTreeSet` invariants |
| `Borrow<T>` | Borrowed `T` must have **identical `Eq`, `Ord`, and `Hash`** to `Self` | Implementing `Borrow<str>` on a case-insensitive key breaks `HashMap::get` |
| `AsRef<T>` | Cheap reference view; **no** `Eq`/`Hash`/`Ord` equivalence required | Use `AsRef` whenever view equivalence differs from `Self`'s equivalence |
| `Deref` | Smart pointer transparently owning/guarding `Target` | Abusing `Deref` to fake inheritance pollutes method resolution permanently |
| `From<T>` | Infallible, lossless conversion | Panicking or truncating in `From`; changing `From` to `TryFrom` is a **major break** |
| `Display` | Explicit contract: human prose vs. stable machine-parseable format | Callers parsing unstable `Display` text unless documented as non-contractual |
| `Debug` | Diagnostic output; never leak secrets/PII | Auto-deriving `Debug` on tokens/passwords exposes credentials in logs |

## 2. Plausible Wrong Turn: `Borrow<str>` on a Case-Insensitive Key

A case-insensitive key looks like a string wrapper, so it is tempting to implement `Borrow<str>` for convenient `HashMap::get("Content-Type")` lookups. That violates `Borrow`'s law because `str`'s `Hash` and `Eq` are case-sensitive while `AsciiKey`'s are not—lookups silently miss. Expose `AsRef<str>` instead, keep `Eq`/`Hash`/`Ord` consistent, and write a delimiter byte (`0xFF`, never valid in UTF-8) in `Hash` to prevent tuple prefix collisions like `("ab", "c")` vs. `("a", "bc")`:

```rust
use core::cmp::Ordering;
use core::hash::{Hash, Hasher};
use std::collections::{BTreeSet, HashSet};

#[derive(Debug, Clone)]
pub struct AsciiKey(String);

impl AsciiKey {
    pub fn new(raw: impl Into<String>) -> Self { Self(raw.into()) }
}

impl AsRef<str> for AsciiKey {
    fn as_ref(&self) -> &str { &self.0 } // Safe: AsRef makes no Eq/Hash promise
}

impl PartialEq for AsciiKey {
    fn eq(&self, other: &Self) -> bool { self.0.eq_ignore_ascii_case(&other.0) }
}
impl Eq for AsciiKey {}

impl Hash for AsciiKey {
    fn hash<H: Hasher>(&self, state: &mut H) {
        for b in self.0.bytes() {
            b.to_ascii_lowercase().hash(state);
        }
        0xFFu8.hash(state); // Delimiter prevents prefix collisions in tuples/slices
    }
}

impl Ord for AsciiKey {
    fn cmp(&self, other: &Self) -> Ordering {
        self.0.bytes().map(|b| b.to_ascii_lowercase())
            .cmp(other.0.bytes().map(|b| b.to_ascii_lowercase()))
    }
}
impl PartialOrd for AsciiKey {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> { Some(self.cmp(other)) }
}

let a = AsciiKey::new("Content-Type");
let b = AsciiKey::new("content-type");
assert_eq!(a, b);
assert_eq!(a.cmp(&b), Ordering::Equal);

let mut hash_set = HashSet::from([a.clone()]);
assert!(!hash_set.insert(b.clone())); // Consistent Hash + Eq
let mut btree_set = BTreeSet::from([a]);
assert!(!btree_set.insert(b)); // Consistent Ord + Eq
```

## 3. Fallible Conversions (`TryFrom`) & Redacted `Debug`

Use `TryFrom` whenever validation can fail, and write custom `Debug` for secret-bearing types so `{:?}` never dumps raw credentials:

```rust
use core::fmt;

#[derive(Debug, PartialEq, Eq)]
pub struct InvalidPort;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NonZeroPort(u16);

impl TryFrom<u32> for NonZeroPort {
    type Error = InvalidPort;
    fn try_from(value: u32) -> Result<Self, Self::Error> {
        let port = u16::try_from(value).map_err(|_| InvalidPort)?;
        if port == 0 { Err(InvalidPort) } else { Ok(Self(port)) }
    }
}

pub struct ApiToken(String);
impl fmt::Debug for ApiToken {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("ApiToken(<redacted>)")
    }
}

assert_eq!(NonZeroPort::try_from(443), Ok(NonZeroPort(443)));
assert_eq!(NonZeroPort::try_from(0), Err(InvalidPort));
assert_eq!(NonZeroPort::try_from(70_000), Err(InvalidPort));

let raw = "sk-live-secret-123";
let token = ApiToken(raw.into());
let dbg = format!("{token:?}");
assert_eq!(dbg, "ApiToken(<redacted>)");
assert!(!dbg.contains(raw));
```

## 4. Verification Gate

- Test `Eq`/`Hash`/`Ord` consistency on **distinct representations of equal values** inside `HashSet` and `BTreeSet`, and verify custom `Hash` impls delimit variable-length byte streams.
- Test boundary/invalid inputs on `TryFrom`, and assert redacted `Debug` output matches the redaction marker and contains no raw secret bytes.
- Audit every `pub` `Copy` and `Deref` impl against six-month evolution: if the type might later own heap/OS resources or is not a smart pointer, remove it before v1.
