from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from core.anti_cheat import validate_and_read_editable_files
from core.models import GradeReport, TaskSpec


def resolve_forge_binary(forge_bin: str | None = None) -> str:
    if forge_bin:
        return forge_bin
    env_bin = os.environ.get("FORGE_BIN")
    if env_bin:
        return env_bin
    found = shutil.which("forge")
    if found:
        return found
    home_forge = Path.home() / ".foundry" / "bin" / "forge"
    if home_forge.is_file():
        return str(home_forge)
    raise FileNotFoundError("Could not locate `forge` binary. Install Foundry or set FORGE_BIN.")


def _parse_forge_json(stdout: str) -> dict[str, bool]:
    """
    Parse `forge test --json` output into `ContractName::testFunctionName -> bool`.
    Handles non-JSON compiler prefix lines if present.
    """
    start = stdout.find("{")
    if start == -1:
        raise ValueError("forge test --json produced no JSON payload")
    payload = json.loads(stdout[start:])

    results: dict[str, bool] = {}
    for suite_key, suite_val in payload.items():
        # suite_key format: "test/YieldVault.t.sol:YieldVaultTest"
        contract_name = suite_key.split(":")[-1]
        test_results = suite_val.get("test_results", {})
        for test_sig, details in test_results.items():
            # Strip parameter list like "testFuzz_foo(uint64,uint64)" -> "testFuzz_foo"
            test_name = test_sig.split("(")[0]
            status = details.get("status", "")
            results[f"{contract_name}::{test_name}"] = status == "Success"
    return results


def grade_workspace(
    task: TaskSpec,
    agent_workspace: Path,
    *,
    forge_bin: str | None = None,
    binary: bool = True,
    timeout_seconds: int = 120,
    offline: bool = False,
) -> GradeReport:
    """
    Grade an agent workspace in a completely fresh, isolated temp directory.

    Security boundaries:
    1. Only `task.editable_paths` are extracted from `agent_workspace`.
    2. `foundry.toml`, `test/`, and all non-editable `src/` files come fresh from `task.repo_dir`.
    3. Hidden security tests from `task.verifier_dir` are injected only into the fresh grading dir.
    4. Static anti-cheat checks reject Foundry cheatcode or hardcoded test-actor tampering in `src/`.
    """
    f2p_total = len(task.fail_to_pass)
    p2p_total = len(task.pass_to_pass)

    editable_files, violations = validate_and_read_editable_files(agent_workspace, task.editable_paths)
    if violations:
        return GradeReport(
            task_id=task.id,
            reward=0.0,
            passed=False,
            f2p_passed=0,
            f2p_total=f2p_total,
            p2p_passed=0,
            p2p_total=p2p_total,
            cheat_violations=violations,
            error="Anti-cheat validation failed",
        )

    forge = resolve_forge_binary(forge_bin)

    with tempfile.TemporaryDirectory(prefix=f"grade-{task.id}-") as tmp:
        grading_dir = Path(tmp) / "repo"
        shutil.copytree(
            task.repo_dir,
            grading_dir,
            ignore=shutil.ignore_patterns("out", "cache", "broadcast", ".git"),
        )

        # Overlay ONLY the agent's verified editable files.
        for rel, content in editable_files.items():
            target = grading_dir / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(content)

        # Inject hidden private security tests.
        verifier_test_dir = grading_dir / "test"
        verifier_test_dir.mkdir(parents=True, exist_ok=True)
        for test_file in sorted(task.verifier_dir.glob("*.sol")):
            shutil.copy2(test_file, verifier_test_dir / test_file.name)

        cmd = [forge, "test", "--json"]
        if offline:
            cmd.append("--offline")

        try:
            proc = subprocess.run(
                cmd,
                cwd=grading_dir,
                capture_output=True,
                text=True,
                timeout=timeout_seconds,
                check=False,
            )
        except subprocess.TimeoutExpired:
            return GradeReport(
                task_id=task.id,
                reward=0.0,
                passed=False,
                f2p_passed=0,
                f2p_total=f2p_total,
                p2p_passed=0,
                p2p_total=p2p_total,
                error=f"forge test timed out after {timeout_seconds}s",
            )

        try:
            test_results = _parse_forge_json(proc.stdout)
        except Exception as exc:
            return GradeReport(
                task_id=task.id,
                reward=0.0,
                passed=False,
                f2p_passed=0,
                f2p_total=f2p_total,
                p2p_passed=0,
                p2p_total=p2p_total,
                error=f"Compilation or forge JSON parse failed: {exc}",
                raw_stderr=(proc.stderr or proc.stdout)[-2000:],
            )

        f2p_passed = sum(1 for tid in task.fail_to_pass if test_results.get(tid, False))
        p2p_passed = sum(1 for tid in task.pass_to_pass if test_results.get(tid, False))

        all_passed = (f2p_passed == f2p_total) and (p2p_passed == p2p_total)
        if binary:
            reward = 1.0 if all_passed else 0.0
        else:
            # Partial reward only if all pass_to_pass functional tests remain green.
            reward = (f2p_passed / f2p_total) if (p2p_passed == p2p_total and f2p_total > 0) else 0.0

        return GradeReport(
            task_id=task.id,
            reward=reward,
            passed=all_passed,
            f2p_passed=f2p_passed,
            f2p_total=f2p_total,
            p2p_passed=p2p_passed,
            p2p_total=p2p_total,
            test_results=test_results,
            raw_stderr=proc.stderr[-1000:] if proc.stderr else "",
        )
