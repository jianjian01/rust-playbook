#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> 1. Checking SKILL.md frontmatter, routes, and markdown links"
python3 - <<'PY'
import glob
import os
import re

skills = sorted(glob.glob("skills/*/SKILL.md"))
assert len(skills) == 4, f"Expected 4 skills, found {len(skills)}: {skills}"

for skill_path in skills:
    skill_dir = os.path.dirname(skill_path)
    skill_name = os.path.basename(skill_dir)
    text = open(skill_path, encoding="utf-8").read()

    # Validate YAML frontmatter per agentskills.io specification
    m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    assert m, f"{skill_path}: missing YAML frontmatter"
    fm = m.group(1)
    name_m = re.search(r"^name:\s*(.+)$", fm, re.M)
    desc_m = re.search(r"^description:\s*(.+)$", fm, re.M)
    assert name_m and desc_m, f"{skill_path}: frontmatter must define name and description"
    name = name_m.group(1).strip()
    desc = desc_m.group(1).strip()
    assert name == skill_name, f"{skill_path}: frontmatter name '{name}' != dir '{skill_name}'"
    assert re.fullmatch(r"[a-z0-9]([a-z0-9-]{0,62}[a-z0-9])?", name), f"{skill_path}: invalid name '{name}'"
    assert 0 < len(desc) <= 1024, f"{skill_path}: description length {len(desc)} out of bounds"

    # Validate SKILL.md routes against files in references/
    routed = sorted(set(
        r for r in re.findall(r"`(references/[^`]+\.md)`", text)
        if "<" not in r and "*" not in r
    ))
    actual = sorted(
        os.path.relpath(p, skill_dir)
        for p in glob.glob(f"{skill_dir}/references/**/*.md", recursive=True)
    )
    # Layer 1 routes top-level edition-2024.md + subdirectories; verify every routed target exists
    for r in routed:
        target = os.path.join(skill_dir, r)
        assert os.path.exists(target), f"{skill_path}: broken route '{r}'"
    if skill_name != "rust-reference":
        assert routed == actual, f"{skill_path}: route mismatch\n  routed={routed}\n  actual={actual}"

    print(f"  [OK] {skill_name}: frontmatter valid, {len(routed)} routes checked")

# Validate relative markdown links in READMEs
for readme in ["README.md", "README.zh-CN.md"]:
    text = open(readme, encoding="utf-8").read()
    for link in re.findall(r"\]\(\./([^)#]+)", text):
        assert os.path.exists(link), f"{readme}: broken link './{link}'"
    print(f"  [OK] {readme}: relative links valid")

# Validate intra-skill cross-references in L2/L3/L4 reference docs (standalone-install safe)
for layer in ["rust-refactoring", "rust-design-guidelines", "rust-engineering-quality"]:
    own_ref_dir = f"skills/{layer}/references"
    for doc in sorted(glob.glob(f"{own_ref_dir}/*.md")):
        text = open(doc, encoding="utf-8").read()
        for ref in re.findall(r"`([a-z0-9-]+\.md)`", text):
            if ref == "SKILL.md":
                continue
            assert os.path.exists(os.path.join(own_ref_dir, ref)), (
                f"{doc}: cross-reference `{ref}` not found in {own_ref_dir} (breaks standalone skill install)"
            )
print("  [OK] Intra-skill cross-references across L2/L3/L4 valid (standalone-safe)")

# Validate .claude-plugin/marketplace.json if present
import json
mp_path = ".claude-plugin/marketplace.json"
if os.path.exists(mp_path):
    mp = json.loads(open(mp_path, encoding="utf-8").read())
    assert mp.get("name") and isinstance(mp.get("plugins"), list) and mp["plugins"], f"{mp_path}: invalid marketplace structure"
    for plugin in mp["plugins"]:
        for sk in plugin.get("skills", []):
            sk_md = os.path.join(sk, "SKILL.md")
            assert os.path.exists(sk_md), f"{mp_path}: missing skill entry '{sk_md}'"
    print(f"  [OK] {mp_path}: valid JSON and skill paths")
PY

echo "==> 2. Running Rust 2024 doctests across L2, L3, and L4"
TOOLCHAINS="${RUSTDOC_TOOLCHAINS:-default}"
for tc in $TOOLCHAINS; do
    if [ "$tc" = "default" ]; then
        CMD=(rustdoc)
        VER="$(rustc --version)"
    else
        CMD=(rustup run "$tc" rustdoc)
        VER="$(rustup run "$tc" rustc --version)"
    fi
    echo "  Toolchain: $VER"
    count=0
    for f in \
        skills/rust-refactoring/references/*.md \
        skills/rust-design-guidelines/references/*.md \
        skills/rust-engineering-quality/references/*.md
    do
        "${CMD[@]}" --test --edition 2024 "$f" >/dev/null
        count=$((count + 1))
    done
    echo "  [OK] $count/27 reference files passed rustdoc --test --edition 2024"
done

echo "==> 3. Running L1 (rust-reference) Edition & version matrix checks"
for tc in $TOOLCHAINS; do
    python3 - "$tc" <<'PY'
import os
import re
import subprocess
import sys
import tempfile

tc = sys.argv[1]
rustc_cmd = ["rustc"] if tc == "default" else ["rustup", "run", tc, "rustc"]
ver_out = subprocess.check_output(rustc_cmd + ["--version"], text=True).strip()
m = re.search(r"rustc\s+(\d+)\.(\d+)\.", ver_out)
assert m, f"Cannot parse rustc version: {ver_out}"
minor = (int(m.group(1)), int(m.group(2)))
print(f"  Toolchain: {ver_out}")

def extract_rust_blocks(path):
    text = open(path, encoding="utf-8").read()
    return re.findall(r"```rust\n(.*?)```", text, re.S)

def check_compile(code, edition, expect_pass, label, expect_err=None, run_main=None):
    with tempfile.TemporaryDirectory() as td:
        src = os.path.join(td, "snippet.rs")
        out = os.path.join(td, "out")
        full_code = code if run_main is None else f"{code}\nfn main() {{\n{run_main}\n}}\n"
        with open(src, "w", encoding="utf-8") as f:
            f.write(full_code)
        crate_args = ["--crate-type=bin"] if run_main is not None else ["--crate-type=lib"]
        res = subprocess.run(
            rustc_cmd + ["--edition", edition] + crate_args + ["-o", out, src],
            capture_output=True,
            text=True,
        )
        if expect_pass:
            assert res.returncode == 0, f"{label} (edition {edition}): expected PASS, got error:\n{res.stderr}"
            if run_main is not None:
                run_res = subprocess.run([out], capture_output=True, text=True)
                assert run_res.returncode == 0, f"{label} (edition {edition}): runtime assertion failed:\n{run_res.stderr}"
        else:
            assert res.returncode != 0, f"{label} (edition {edition}): expected FAIL, but compiled cleanly"
            if expect_err:
                assert expect_err in res.stderr, f"{label} (edition {edition}): expected '{expect_err}' in stderr, got:\n{res.stderr}"

# 1) tail-expression-scope.md: Direction 1, Direction 2, and self-contained Fix
tail_blocks = extract_rust_blocks("skills/rust-reference/references/edition-2024/tail-expression-scope.md")
assert len(tail_blocks) >= 3, "Expected 3 rust blocks in tail-expression-scope.md"
check_compile(tail_blocks[0], "2021", False, "tail-expression Direction 1", expect_err="E0597")
check_compile(tail_blocks[0], "2024", True,  "tail-expression Direction 1")
check_compile(tail_blocks[1], "2021", True,  "tail-expression Direction 2")
check_compile(tail_blocks[1], "2024", False, "tail-expression Direction 2", expect_err="E0716")
check_compile(tail_blocks[2], "2021", True,  "tail-expression Fixed (self-contained)")
check_compile(tail_blocks[2], "2024", True,  "tail-expression Fixed (self-contained)")

# 2) let-chains.md: Edition 2024 + rustc >= 1.88 matrix & short-circuit fallback
let_blocks = extract_rust_blocks("skills/rust-reference/references/edition-2024/let-chains.md")
assert len(let_blocks) >= 2, "Expected 2 rust blocks in let-chains.md"
short_circuit_test = """
    let mut fetched = false;
    assert!(!{fn_name}(|| Some(1), |_| false, |_| { fetched = true; Some("admin") }));
    assert!(!fetched, "short-circuit broken: fetch_role should not run when inactive");
    assert!({fn_name}(|| Some(1), |_| true, |_| Some("admin")));
"""
check_compile(let_blocks[0], "2021", False, "let-chains syntax")
if minor >= (1, 88):
    check_compile(let_blocks[0], "2024", True, "let-chains syntax (rustc >= 1.88)", run_main=short_circuit_test.replace("{fn_name}", "check_access"))
else:
    check_compile(let_blocks[0], "2024", False, "let-chains syntax (rustc < 1.88)")
check_compile(let_blocks[1], "2021", True, "let-chains compat fallback", run_main=short_circuit_test.replace("{fn_name}", "check_access_compat"))
check_compile(let_blocks[1], "2024", True, "let-chains compat fallback", run_main=short_circuit_test.replace("{fn_name}", "check_access_compat"))

# 3) if-let-scope.md: runtime drop-timing difference between Edition 2021 and 2024
if_let_blocks = extract_rust_blocks("skills/rust-reference/references/edition-2024/if-let-scope.md")
assert len(if_let_blocks) >= 1, "Expected rust block in if-let-scope.md"
check_compile(if_let_blocks[0], "2021", True, "if-let-scope drop timing", run_main="assert!(!observe_else_lock_state(&Mutex::new(None)));")
check_compile(if_let_blocks[0], "2024", True, "if-let-scope drop timing", run_main="assert!(observe_else_lock_state(&Mutex::new(None)));")

print("  [OK] L1 Edition & version matrix checks passed (12 assertions)")
PY
done

echo "==> All checks passed!"
