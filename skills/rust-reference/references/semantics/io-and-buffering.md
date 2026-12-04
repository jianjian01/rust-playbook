# I/O & Buffering Contracts (`Read`, `Write`, `BufReader`, `BufWriter`)

- **Applicability**: Rust 2024 baseline (`rustc >= 1.85.0`). Use when implementing or calling `std::io::Read` / `Write`, deciding whether to retry after `read_exact` / `write_all` errors, unwrapping `BufReader` / `BufWriter`, or distinguishing `flush()` from durable disk sync.
- **Official References**:
  - [`std::io::Read` & `read_exact`](https://doc.rust-lang.org/std/io/trait.Read.html#method.read_exact)
  - [`std::io::Write` & `write_all`](https://doc.rust-lang.org/std/io/trait.Write.html#method.write_all)
  - [`std::io::BufReader::into_inner`](https://doc.rust-lang.org/std/io/struct.BufReader.html#method.into_inner)
  - [`std::io::BufWriter`](https://doc.rust-lang.org/std/io/struct.BufWriter.html)
  - [`std::fs::File::sync_all` & `sync_data`](https://doc.rust-lang.org/std/fs/struct.File.html#method.sync_all)

---

## 1. Short Reads/Writes & `ErrorKind::Interrupted`

- **Exact Rule**:
  - `Read::read(&mut buf)` and `Write::write(&buf)` are **explicitly allowed to return `Ok(n)` with `0 < n < buf.len()`** (short read/write) even when more data/space is available.
  - `read` returning `Ok(0)` indicates either **EOF** or that `buf.len() == 0`. `write` returning `Ok(0)` indicates the writer can no longer accept bytes (not necessarily an error by itself, though `write_all` turns it into `ErrorKind::WriteZero`).
  - Both `read` and `write` may return `Err(e)` with `e.kind() == ErrorKind::Interrupted` (`EINTR`); callers implementing manual loops should retry on `Interrupted`, whereas `read_exact` and `write_all` retry `Interrupted` internally.

---

## 2. Partial-Failure Contracts: `read_exact` & `write_all`

- **`Read::read_exact(&mut buf)`**:
  - If it returns `Err` (including `ErrorKind::UnexpectedEof`), **the contents of `buf` are unspecified**—some prefix may have been overwritten while the rest remains untouched. Never assume `buf` is unchanged or contains a clean zero-padded prefix.
- **`Write::write_all(&buf)`**:
  - If it returns `Err`, **some prefix of `buf` may already have been written to the underlying sink**, and the error does **not** report how many bytes were committed.
  - **Caller contract**: Only retry `write_all(buf)` if the underlying sink or protocol is idempotent / framed to tolerate duplicate replay; otherwise track written byte counts manually with `Write::write`.

```rust
use std::io::{ErrorKind, Write};

fn write_all_partial_commit_demo() {
    let mut sink = [0u8; 2];
    let err = (&mut sink[..]).write_all(b"abc").unwrap_err();
    assert_eq!(err.kind(), ErrorKind::WriteZero);
    assert_eq!(&sink, b"ab"); // first 2 bytes were already committed before Err!
}
```

---

## 3. `BufReader::into_inner()` Discards Buffered Data

- **Exact Rule**: `BufReader` reads ahead from the underlying reader into its internal buffer. Calling `buf_reader.into_inner()` **discards any unread bytes sitting in that buffer**, permanently losing them if the underlying stream is non-seekable (such as a TCP stream or pipe).
- **Caller contract**: Before unwrapping `BufReader`, inspect/consume `buf_reader.buffer()` (or chain it via `Cursor::new(leftover).chain(inner)`) if you need to preserve unread lookahead bytes.

```rust
use std::io::{BufRead, BufReader, Cursor, Read};

fn bufreader_discard_demo() {
    let mut br = BufReader::new(Cursor::new(b"hello\nworld".as_slice()));
    let mut line = String::new();
    br.read_line(&mut line).unwrap();
    assert_eq!(line, "hello\n");

    // `into_inner()` discards `"world"` which was already read into `br`'s internal buffer!
    let mut inner = br.into_inner();
    let mut rest = String::new();
    inner.read_to_string(&mut rest).unwrap();
    assert_eq!(rest, ""); // `"world"` was lost!
}
```

---

## 4. `BufWriter::drop` Ignores Flush Errors & `flush()` ≠ Disk Sync

- **`BufWriter::drop` silently ignores errors**: Dropping a `BufWriter` attempts to flush its buffer, **but any I/O error during drop is silently discarded**. For critical writes, call `writer.flush()?` (or `writer.into_inner()?`, which flushes and returns `Result<W, IntoInnerError<BufWriter<W>>>`) before dropping.
- **`Write::flush()` vs. `File::sync_data()` / `File::sync_all()`**:
  - `Write::flush()` only pushes userspace buffers (e.g., `BufWriter`) to the **OS kernel page cache**; on a raw `std::fs::File`, `flush()` is a **no-op**.
  - Durability across power loss / OS crash requires `File::sync_data()` (flushes file data + required metadata) or `File::sync_all()` (flushes all data and metadata, equivalent to `fsync`).
