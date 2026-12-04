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

# Validate cross-references in L2/L3/L4 reference docs
all_ref_dirs = [f"skills/{s}/references" for s in [
    "rust-reference", "rust-refactoring", "rust-design-guidelines", "rust-engineering-quality"
]]
for layer in ["rust-refactoring", "rust-design-guidelines", "rust-engineering-quality"]:
    for doc in sorted(glob.glob(f"skills/{layer}/references/*.md")):
        text = open(doc, encoding="utf-8").read()
        for ref in re.findall(r"`([a-z0-9-]+\.md)`", text):
            if ref == "SKILL.md":
                continue
            assert any(os.path.exists(os.path.join(d, ref)) for d in all_ref_dirs), (
                f"{doc}: broken cross-reference `{ref}`"
            )
print("  [OK] Cross-references across L2/L3/L4 valid")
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
    echo "  [OK] $count/26 reference files passed rustdoc --test --edition 2024"
done

echo "==> All checks passed!"
