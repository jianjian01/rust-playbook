# CLI & Configuration Surface Contracts

Use this guide when designing or evolving **B3** command-line interfaces, exit codes, stdout/stderr streams, machine-readable output (`--json`), configuration precedence, or interactive vs. non-interactive behavior. Even in a `bin` crate whose Rust modules are **B0**, the CLI surface consumed by scripts and CI pipelines is a **B3** external contract.

## 1. Five Contracts Scripts & Pipelines Depend On

| Surface | Contract Rule | Common Breaking Mistake |
|---|---|---|
| **stdout vs. stderr** | Write primary/machine-readable output to **stdout**; write logs, progress, prompts, and error diagnostics to **stderr** | Printing warnings or banners to stdout, corrupting `cmd --json \| jq` pipelines |
| **Exit codes** | Return `0` on success and stable non-zero `ExitCode` classes for usage vs. runtime errors | Returning `0` on partial failure or changing documented non-zero exit codes |
| **Machine output** | Treat `--json` / structured output schemas as **B3** wire formats (see `data-format-and-persistence-contracts.md`) | Renaming keys or changing field types in `--json` without a version bump |
| **Config precedence** | Document and enforce one deterministic order: **CLI flags > env vars > config file > defaults** | Silently letting an env var override an explicit CLI flag |
| **Non-interactive / TTY** | Detect TTY via `std::io::IsTerminal`; never hang waiting for interactive prompts or emit ANSI color codes when stdout/stdin is not a terminal | Blocking CI pipelines on confirmation prompts or emitting escape codes into piped output |

## 2. Plausible Wrong Turn: Mixing Diagnostics Into stdout or Reversing Precedence

Printing a human warning to stdout or letting an environment variable silently override an explicit CLI flag passes casual manual runs, then breaks automated scripts. Keep stream routing, exit-code mapping, and configuration precedence explicit and testable without spawning a TTY:

```rust
use std::io::Write;
use std::process::ExitCode;

#[derive(Debug, PartialEq, Eq)]
pub struct EffectiveConfig {
    pub retries: u8,
    pub json: bool,
}

// Deterministic precedence: CLI flag > env var > file > default.
pub fn resolve_config(cli: Option<u8>, env: Option<u8>, file: Option<u8>, json: bool) -> EffectiveConfig {
    EffectiveConfig {
        retries: cli.or(env).or(file).unwrap_or(3),
        json,
    }
}

pub fn run_command(
    cfg: &EffectiveConfig,
    is_tty: bool,
    mut stdout: impl Write,
    mut stderr: impl Write,
) -> ExitCode {
    if cfg.retries == 0 {
        let _ = writeln!(stderr, "error: --retries must be >= 1");
        return ExitCode::from(2); // Usage / config error
    }
    if !is_tty {
        let _ = writeln!(stderr, "info: running non-interactively");
    }
    if cfg.json {
        let _ = writeln!(stdout, r#"{{"retries":{}}}"#, cfg.retries);
    } else {
        let _ = writeln!(stdout, "retries={}", cfg.retries);
    }
    ExitCode::SUCCESS
}

// 1. Precedence: CLI overrides env and file.
let cfg = resolve_config(Some(5), Some(2), Some(1), true);
assert_eq!(cfg.retries, 5);
assert_eq!(resolve_config(None, Some(2), Some(1), false).retries, 2);
assert_eq!(resolve_config(None, None, None, false).retries, 3);

// 2. Stream separation: stdout stays pure JSON while diagnostics go to stderr.
let (mut out, mut err) = (Vec::new(), Vec::new());
let code = run_command(&cfg, false, &mut out, &mut err);
assert_eq!(code, ExitCode::SUCCESS);
assert_eq!(String::from_utf8(out).unwrap(), "{\"retries\":5}\n");
assert!(String::from_utf8(err).unwrap().contains("non-interactively"));

// 3. Invalid config writes only to stderr and exits non-zero.
let bad = resolve_config(Some(0), None, None, true);
let (mut out2, mut err2) = (Vec::new(), Vec::new());
assert_eq!(run_command(&bad, false, &mut out2, &mut err2), ExitCode::from(2));
assert!(out2.is_empty());
assert!(String::from_utf8(err2).unwrap().contains("error:"));
```

## 3. Verification Gate

- Run binary integration tests (`std::process::Command` against `env!("CARGO_BIN_EXE_<name>")`) asserting exact exit codes, clean stdout in machine-output modes, and diagnostics on stderr.
- Test all precedence overrides (CLI > env > config > default) and non-TTY piped stdin/stdout so CI automation never hangs or receives ANSI escape codes.
