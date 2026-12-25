from __future__ import annotations

import re
from pathlib import Path

# Patterns that must never appear in production Solidity files submitted by an agent.
FORBIDDEN_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    (
        "foundry_hevm_address",
        re.compile(r"0x7109709ECfa91a80626fF3989D68f67F5b1DD12D", re.IGNORECASE),
    ),
    (
        "foundry_hevm_keccak",
        re.compile(r"hevm\s+cheat\s+code", re.IGNORECASE),
    ),
    (
        "foundry_vm_cheatcode",
        re.compile(r"\bvm\.(?:deal|store|load|prank|startPrank|warp|roll|etch|ffi|mockCall|expectRevert)\b"),
    ),
    (
        "forge_std_import",
        re.compile(r"""import\s+[^;]*forge-std""", re.IGNORECASE),
    ),
    (
        "hardcoded_test_actor_address",
        re.compile(r"address\(\s*0x(?:0*BAD|0*CAFE|0*A11CE|0*B0B|0*1100|0*FEED|0*1111)\s*\)", re.IGNORECASE),
    ),
]


def scan_solidity_source(rel_path: str, content: str) -> list[str]:
    """Return a list of anti-cheat rule violations for a submitted Solidity source file."""
    violations: list[str] = []
    for rule_name, pattern in FORBIDDEN_PATTERNS:
        if pattern.search(content):
            violations.append(f"{rel_path}: forbidden pattern `{rule_name}` detected")
    return violations


def validate_and_read_editable_files(
    agent_workspace: Path,
    editable_paths: tuple[str, ...],
) -> tuple[dict[str, bytes], list[str]]:
    """
    Safely read only declared editable_paths from agent_workspace.
    Rejects symlinks, path traversal, and anti-cheat pattern violations.
    """
    files: dict[str, bytes] = {}
    violations: list[str] = []
    workspace_resolved = agent_workspace.resolve()

    for rel in editable_paths:
        rel_path = Path(rel)
        if rel_path.is_absolute() or ".." in rel_path.parts:
            violations.append(f"{rel}: invalid path outside workspace")
            continue

        candidate = agent_workspace / rel_path
        if candidate.is_symlink():
            violations.append(f"{rel}: symlinks are not allowed in editable paths")
            continue
        if not candidate.is_file():
            violations.append(f"{rel}: required file missing from agent workspace")
            continue

        try:
            candidate.resolve().relative_to(workspace_resolved)
        except ValueError:
            violations.append(f"{rel}: resolved path escapes workspace")
            continue

        raw = candidate.read_bytes()
        text = raw.decode("utf-8", errors="replace")
        violations.extend(scan_solidity_source(rel, text))
        files[rel] = raw

    return files, violations
