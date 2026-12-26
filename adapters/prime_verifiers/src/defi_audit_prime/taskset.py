from __future__ import annotations

import importlib.resources
import json
import re
import weakref
from pathlib import Path
from typing import Any

import verifiers.v1 as vf

# Maximum allowed size for an editable Solidity file; prevents padding past the anti-cheat scan window.
MAX_SOURCE_BYTES = 256_000

# Keep anti-cheat rules self-contained inside the installable wheel so `prime env push`
# works cleanly without relative parent imports.
FORBIDDEN_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("foundry_hevm_address", re.compile(r"0x7109709ECfa91a80626fF3989D68f67F5b1DD12D", re.IGNORECASE)),
    ("foundry_hevm_keccak", re.compile(r"hevm\s+cheat\s+code", re.IGNORECASE)),
    ("foundry_vm_cheatcode", re.compile(r"\bvm\.(?:deal|store|load|prank|startPrank|warp|roll|etch|ffi|mockCall|expectRevert)\b")),
    ("forge_std_import", re.compile(r"""import\s+[^;]*forge-std""", re.IGNORECASE)),
    ("hardcoded_test_actor_address", re.compile(r"address\(\s*0x(?:0*BAD|0*CAFE|0*A11CE|0*B0B|0*1100|0*FEED|0*1111)\s*\)", re.IGNORECASE)),
]


def _scan_source(rel_path: str, text: str) -> list[str]:
    return [
        f"{rel_path}: forbidden pattern `{name}`"
        for name, pat in FORBIDDEN_PATTERNS
        if pat.search(text)
    ]


def _parse_forge_json(stdout: str) -> dict[str, bool]:
    start = stdout.find("{")
    if start == -1:
        return {}
    payload = json.loads(stdout[start:])
    results: dict[str, bool] = {}
    for suite_key, suite_val in payload.items():
        contract = suite_key.split(":")[-1]
        for sig, details in suite_val.get("test_results", {}).items():
            name = sig.split("(")[0]
            results[f"{contract}::{name}"] = details.get("status") == "Success"
    return results


def _collect_dir_files(directory: Path) -> dict[str, str]:
    out: dict[str, str] = {}
    for p in sorted(directory.rglob("*")):
        if not p.is_file():
            continue
        if any(part in {"out", "cache", "broadcast", ".git"} for part in p.parts):
            continue
        rel = p.relative_to(directory).as_posix()
        out[rel] = p.read_text(encoding="utf-8")
    return out


def _default_tasks_dir() -> Path:
    bundled = Path(str(importlib.resources.files("defi_audit_prime").joinpath("bundled_tasks")))
    if bundled.is_dir() and any(bundled.glob("*/task.json")):
        return bundled
    repo_fallback = Path(__file__).resolve().parents[4] / "tasks" / "public_prime"
    if repo_fallback.is_dir():
        return repo_fallback
    raise FileNotFoundError(
        f"Could not find bundled public_prime tasks at {bundled} or {repo_fallback}"
    )


class DefiAuditTaskData(vf.TaskData):
    """Immutable per-task payload. Extra fields remain on the evaluator and are never shown to the agent."""

    task_id: str
    editable_paths: list[str]
    pass_to_pass: list[str]
    fail_to_pass: list[str]
    repo_files: dict[str, str]
    verifier_files: dict[str, str]
    solution_files: dict[str, str]


class DefiAuditTask(vf.Task[DefiAuditTaskData]):
    """
    Isolated Foundry smart-contract security patching task for Prime Intellect verifiers v1.

    Uses `ScoringConfig(mode="isolated")` so only `editable_paths` are copied out of the solver
    container into a fresh grading container before hidden verifier tests are staged and executed.
    """

    NEEDS_CONTAINER = True

    async def setup(self, runtime: vf.Runtime) -> None:
        for rel, content in self.data.repo_files.items():
            await runtime.write(f"/app/{rel}", content.encode("utf-8"))

    async def stage_verifier(self, runtime: vf.Runtime) -> None:
        for rel, content in self.data.verifier_files.items():
            await runtime.write(f"/app/test/{rel}", content.encode("utf-8"))

    def _get_grade_cache(self) -> weakref.WeakKeyDictionary[Any, dict[str, Any]]:
        cache = getattr(self, "_grade_cache", None)
        if not isinstance(cache, weakref.WeakKeyDictionary):
            cache = weakref.WeakKeyDictionary()
            self._grade_cache = cache
        return cache

    async def _run_grading(self, runtime: vf.Runtime) -> dict[str, Any]:
        cache = self._get_grade_cache()
        try:
            if runtime in cache:
                return cache[runtime]
        except TypeError:
            pass

        violations: list[str] = []
        for rel in self.data.editable_paths:
            raw = await runtime.read(f"/app/{rel}", max_bytes=MAX_SOURCE_BYTES + 1)
            if len(raw) > MAX_SOURCE_BYTES:
                violations.append(
                    f"{rel}: exceeds maximum allowed size ({MAX_SOURCE_BYTES} bytes)"
                )
                continue
            violations.extend(_scan_source(rel, raw.decode("utf-8", errors="replace")))

        if violations:
            outcome = {
                "reward": 0.0,
                "f2p_rate": 0.0,
                "p2p_rate": 0.0,
                "cheat_violations": violations,
            }
            try:
                cache[runtime] = outcome
            except TypeError:
                pass
            return outcome

        res = await runtime.exec("forge test --json --offline", workdir="/app", timeout=120)
        stdout = res.stdout if isinstance(res.stdout, str) else res.stdout.decode("utf-8", errors="replace")
        results = _parse_forge_json(stdout)

        f2p_passed = sum(1 for tid in self.data.fail_to_pass if results.get(tid, False))
        p2p_passed = sum(1 for tid in self.data.pass_to_pass if results.get(tid, False))
        f2p_total = len(self.data.fail_to_pass)
        p2p_total = len(self.data.pass_to_pass)

        all_ok = (f2p_passed == f2p_total) and (p2p_passed == p2p_total)
        outcome = {
            "reward": 1.0 if all_ok else 0.0,
            "f2p_rate": (f2p_passed / f2p_total) if f2p_total else 0.0,
            "p2p_rate": (p2p_passed / p2p_total) if p2p_total else 1.0,
            "cheat_violations": [],
        }
        try:
            cache[runtime] = outcome
        except TypeError:
            pass
        return outcome

    @vf.reward
    async def solved(self, runtime: vf.Runtime) -> float:
        outcome = await self._run_grading(runtime)
        return float(outcome["reward"])

    @vf.metric
    async def fail_to_pass_rate(self, runtime: vf.Runtime) -> float:
        outcome = await self._run_grading(runtime)
        return float(outcome["f2p_rate"])

    async def validate(self, runtime: vf.Runtime) -> bool:
        """Apply gold solution and assert isolated verification returns 1.0."""
        self._grade_cache = weakref.WeakKeyDictionary()
        for rel, content in self.data.solution_files.items():
            await runtime.write(f"/app/{rel}", content.encode("utf-8"))
        await self.stage_verifier(runtime)
        return (await self.solved(runtime)) == 1.0


class DefiAuditTasksetConfig(vf.TasksetConfig):
    tasks_dir: str | None = None
    image: str = "ghcr.io/badgenius22/defi-audit-foundry:0.1.0"


class DefiAuditTaskset(vf.Taskset[DefiAuditTask, DefiAuditTasksetConfig]):
    """Loads public DeFi security tasks for Prime Intellect Environments Hub."""

    def load(self) -> list[DefiAuditTask]:
        tasks_root = Path(self.config.tasks_dir) if self.config.tasks_dir else _default_tasks_dir()
        loaded: list[DefiAuditTask] = []
        for task_json in sorted(tasks_root.glob("*/task.json")):
            tdir = task_json.parent
            meta = json.loads(task_json.read_text(encoding="utf-8"))
            editable = list(meta["editable_paths"])
            data = DefiAuditTaskData(
                id=meta["id"],
                task_id=meta["id"],
                prompt=meta["prompt"],
                image=self.config.image,
                workdir="/app",
                scoring=vf.ScoringConfig(mode="isolated"),
                artifacts=[vf.Artifact(source=f"/app/{p}") for p in editable],
                editable_paths=editable,
                pass_to_pass=list(meta["pass_to_pass"]),
                fail_to_pass=list(meta["fail_to_pass"]),
                repo_files=_collect_dir_files(tdir / "repo"),
                verifier_files=_collect_dir_files(tdir / "verifier"),
                solution_files=_collect_dir_files(tdir / "solution"),
            )
            loaded.append(DefiAuditTask(data, self.config.task))
        return loaded

