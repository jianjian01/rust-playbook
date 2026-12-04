# Wire Format & Persistence Compatibility Contracts

Use this guide when designing or evolving **B3** external data formats—network wire protocols, on-disk files, snapshots, caches, IPC payloads, or migration schemas. Remember: **a same-version round-trip test (`decode(encode(v2)) == v2`) proves nothing about upgrade or rollback compatibility.**

## 1. Compatibility Directions & Rollback Safety

Explicitly declare which directions your release must support before editing a schema:

| Direction | Meaning | Typical Silent Break |
|---|---|---|
| **Backward compatible** | New reader (`v2`) reads old data (`v1`) | Requiring a newly added field without a default/fallback, or rejecting legacy enum tags |
| **Forward compatible** | Old reader (`v1`) reads new data (`v2`) | Adding a new field/tag when `v1` rejects unknown fields (e.g., strict `deny_unknown_fields` or fixed-length framing without length prefixes) |
| **Rollback safe** | `v2` writes data, then deployment rolls back to `v1` | Performing destructive in-place migrations during startup before `v2` is proven healthy |
| **Crash / truncation safe** | Partial writes or mid-migration crashes leave recoverable state | Overwriting a file in place without write-temp + sync + atomic rename, or omitting checksums/length bounds |

**Two-phase rollouts for breaking schema changes:** Ship reader support for the new field/format in release `N`, verify rollback readiness, and enable writers in release `N+1` (or write versioned envelopes with explicit capability negotiation).

## 2. Plausible Wrong Turn: Testing Only Same-Version Round-Trips

Adding an optional `region` field and testing `v2::decode(v2::encode(x))` passes locally, yet breaks production if `v1` rejects unknown fields (forward break) or `v2` fails when `region` is absent in stored `v1` payloads (backward break). Always test **cross-version golden fixtures** (`v1 -> v2`, `v2 -> v1`) plus **truncated input**:

```rust
// Simple key=value line format (framework-agnostic; the same rules apply to Serde/Protobuf/CBOR).
#[derive(Debug, PartialEq, Eq)]
pub struct RecordV1 {
    pub id: u32,
}

#[derive(Debug, PartialEq, Eq)]
pub struct RecordV2 {
    pub id: u32,
    pub region: Option<String>, // Added in v2; optional so v1 payloads still decode
}

#[derive(Debug, PartialEq, Eq)]
pub enum DecodeError { MissingId, TruncatedFrame, InvalidField }

pub fn encode_v1(r: &RecordV1) -> String { format!("id={}\nEND\n", r.id) }
pub fn encode_v2(r: &RecordV2) -> String {
    let mut out = format!("id={}\n", r.id);
    if let Some(reg) = &r.region {
        out.push_str(&format!("region={reg}\n"));
    }
    out.push_str("END\n");
    out
}

// Forward-compatible v1 reader: skips unknown keys instead of rejecting them.
pub fn decode_v1(raw: &str) -> Result<RecordV1, DecodeError> {
    if !raw.ends_with("END\n") { return Err(DecodeError::TruncatedFrame); }
    let mut id = None;
    for line in raw.lines().take_while(|&l| l != "END") {
        let (k, v) = line.split_once('=').ok_or(DecodeError::InvalidField)?;
        if k == "id" { id = Some(v.parse().map_err(|_| DecodeError::InvalidField)?); }
    }
    Ok(RecordV1 { id: id.ok_or(DecodeError::MissingId)? })
}

// Backward-compatible v2 reader: defaults missing `region` to `None`.
pub fn decode_v2(raw: &str) -> Result<RecordV2, DecodeError> {
    if !raw.ends_with("END\n") { return Err(DecodeError::TruncatedFrame); }
    let mut id = None;
    let mut region = None;
    for line in raw.lines().take_while(|&l| l != "END") {
        let (k, v) = line.split_once('=').ok_or(DecodeError::InvalidField)?;
        match k {
            "id" => id = Some(v.parse().map_err(|_| DecodeError::InvalidField)?),
            "region" => region = Some(v.to_owned()),
            _ => {} // Preserve forward compatibility with future v3 fields
        }
    }
    Ok(RecordV2 { id: id.ok_or(DecodeError::MissingId)?, region })
}

let v1_bytes = encode_v1(&RecordV1 { id: 7 });
let v2_bytes = encode_v2(&RecordV2 { id: 7, region: Some("us".into()) });

assert_eq!(decode_v2(&v1_bytes), Ok(RecordV2 { id: 7, region: None })); // Backward compat
assert_eq!(decode_v1(&v2_bytes), Ok(RecordV1 { id: 7 }));               // Forward / rollback compat
assert_eq!(decode_v2("id=7\nreg"), Err(DecodeError::TruncatedFrame));   // Crash/truncation safety
```

Note on ecosystem serializers (e.g., Serde): `#[serde(default)]` helps **backward** compatibility (new reader, old data), while **forward** compatibility (old reader, new data) depends on whether the old reader ignores unknown fields/variants and on the underlying format's framing.

## 3. Verification Gate

- Keep checked-in **immutable golden fixtures** for every still-supported historical version (`v1`, `v2`, ...); never regenerate old fixtures to make a failing test pass.
- Test all declared compatibility edges (`v1 -> v2`, `v2 -> v1`, unknown future fields/tags, and truncated/corrupted mid-write payloads).
- For persistent files, verify crash/rollback safety (atomic write-temp + rename, idempotent or resumable migrations).
