# Text Encoding & Platform Path Contracts (`str`, `char`, `OsStr`, `Path`)

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when slicing/truncating UTF-8 strings, counting characters vs. bytes, converting between `OsStr`/`Path` and `String`, or joining user/platform paths with `Path::join`.
- **Official References**:
  - [`str` Primitive Type (UTF-8 Invariant)](https://doc.rust-lang.org/std/primitive.str.html)
  - [`std::ffi::OsStr::as_encoded_bytes`](https://doc.rust-lang.org/std/ffi/os_str/struct.OsStr.html#method.as_encoded_bytes)
  - [`std::path::Path::join`](https://doc.rust-lang.org/std/path/struct.Path.html#method.join)

---

## 1. UTF-8 Byte Indexing & `char` vs. Grapheme Clusters

- **Exact Rules**:
  1. `&str` and `String` are guaranteed valid UTF-8. Slicing (`&s[a..b]`) and `split_at(i)` take **byte indices**, **not** character indices—indexing inside a multi-byte UTF-8 sequence **panics at runtime**.
  2. Always validate with `s.is_char_boundary(i)` (or find a safe prefix via `.char_indices()` / `floor_char_boundary` on newer toolchains) before byte slicing.
  3. **`char` is a Unicode Scalar Value (4 bytes), NOT a user-perceived character (grapheme cluster)**: `"e\u{0301}".chars().count() == 2` (base `e` + combining accent), and emoji ZWJ sequences span multiple `char`s. Slicing at a `char` boundary is UTF-8 valid, but can still split a grapheme cluster visually.

```rust
fn utf8_boundary_demo() {
    let s = "a中b"; // bytes: 'a' (1), '中' (3), 'b' (1) -> total 5 bytes
    assert!(s.is_char_boundary(1));
    assert!(!s.is_char_boundary(2)); // `&s[..2]` panics!
    assert_eq!(&s[..4], "a中");
}
```

---

## 2. Lossless vs. Lossy Conversions & `OsStr` Encoding

- **Exact Rules**:
  - OS paths and environment strings (`OsStr`/`OsString`/`Path`/`PathBuf`) are **not** guaranteed valid UTF-8 (Unix allows arbitrary non-NUL bytes; Windows allows unpaired UTF-16 surrogates, represented internally as WTF-8).
  - **`to_str()`** returns `Option<&str>` (lossless, fails with `None` on non-UTF-8).
  - **`to_string_lossy()`** replaces invalid sequences with `U+FFFD` (``)—it is **irreversible**! Never convert a `Path`/`OsStr` via `to_string_lossy()` and pass the resulting `String` back to filesystem APIs expecting to reopen the original file.
  - **`OsStr::as_encoded_bytes()`** (stabilized in Rust 1.74.0) returns an unspecified, self-synchronizing superset of UTF-8. You may only pass those bytes back to `unsafe { OsStr::from_encoded_bytes_unchecked(...) }` if they came from `as_encoded_bytes()` (or valid UTF-8) and were split only at valid UTF-8 / ASCII boundaries. Never assume `as_encoded_bytes()` is valid UTF-8.

---

## 3. `Path::join` Replacement Semantics (Absolute Paths & Windows Prefixes)

- **Exact Rule**: Calling `base.join(other)` **replaces `base` completely** whenever `other` is an absolute path (e.g., starts with `/` on Unix) or carries a Windows root/prefix (e.g., `C:\...`, `\foo`, `\\server\share`)!
- **Security & Correctness Impact**: Joining untrusted user input (`base.join(user_input)`) does **not** confine the result inside `base`—both absolute paths (replacement) and `..` components can escape `base`.

```rust
use std::path::Path;

fn path_join_replacement_demo() {
    let base = Path::new("/var/data");
    // Joining an absolute path REPLACES `base` completely!
    assert_eq!(base.join("/etc/passwd"), Path::new("/etc/passwd"));
    // Relative join appends normally:
    assert_eq!(base.join("app/file.txt"), Path::new("/var/data/app/file.txt"));
}
```

- **Caller contract**: Validate path components (e.g., reject `Component::RootDir`, `Component::Prefix`, and `Component::ParentDir` or canonicalize and check `.starts_with(canonical_base)`) whenever confining paths to a directory.
