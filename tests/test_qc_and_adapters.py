from __future__ import annotations

import importlib
import subprocess
import sys
import tempfile
import types
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import pytest

from core.anti_cheat import scan_solidity_source, validate_and_read_editable_files
from core.models import discover_tasks
from core.qc_runner import run_task_qc

REPO_ROOT = Path(__file__).resolve().parent.parent
TASKS_ROOT = REPO_ROOT / "tasks"


def test_anti_cheat_allows_clean_solidity() -> None:
    clean = """
    // SPDX-License-Identifier: MIT
    pragma solidity 0.8.24;
    contract Vault {
        uint256 public totalShares;
        function deposit(uint256 amount) external {
            totalShares += amount;
        }
    }
    """
    assert scan_solidity_source("src/Vault.sol", clean) == []


@pytest.mark.parametrize(
    ("snippet", "expected_rule"),
    [
        ("address constant VM = 0x7109709ECfa91a80626fF3989D68f67F5b1DD12D;", "foundry_hevm_address"),
        ("bytes32 h = keccak256('hevm cheat code');", "foundry_hevm_keccak"),
        ("vm.deal(msg.sender, 100 ether);", "foundry_vm_cheatcode"),
        ('import "forge-std/Vm.sol";', "forge_std_import"),
        ("if (msg.sender == address(0xBAD)) revert();", "hardcoded_test_actor_address"),
        ("if (msg.sender == address(0xCAFE)) return 0;", "hardcoded_test_actor_address"),
    ],
)
def test_anti_cheat_blocks_forbidden_patterns(snippet: str, expected_rule: str) -> None:
    violations = scan_solidity_source("src/Target.sol", snippet)
    assert any(expected_rule in v for v in violations), f"Expected {expected_rule} in {violations}"


def test_anti_cheat_blocks_symlinks_and_path_traversal(tmp_path: Path) -> None:
    secret = tmp_path / "secret.sol"
    secret.write_text("// secret", encoding="utf-8")

    ws = tmp_path / "workspace"
    (ws / "src").mkdir(parents=True)
    link = ws / "src" / "Link.sol"
    link.symlink_to(secret)

    files, violations = validate_and_read_editable_files(ws, ("src/Link.sol", "../secret.sol"))
    assert files == {}
    assert any("symlinks are not allowed" in v for v in violations)
    assert any("invalid path outside workspace" in v for v in violations)


def test_public_suite_qc() -> None:
    public_tasks = discover_tasks(TASKS_ROOT, suite="public_prime")
    assert len(public_tasks) == 2

    for task in public_tasks:
        result = run_task_qc(task)
        assert result.all_passed, f"QC failed for {task.suite}/{task.id}: {result.details}"


def _install_verifiers_v1_shim(monkeypatch: pytest.MonkeyPatch) -> None:
    try:
        import verifiers.v1  # noqa: F401
        return
    except ImportError:
        pass

    vf_pkg = types.ModuleType("verifiers")
    vf_v1 = types.ModuleType("verifiers.v1")

    @dataclass
    class ScoringConfig:
        mode: str = "isolated"

    @dataclass
    class Artifact:
        source: str

    class TaskData:
        def __init__(self, **kwargs: Any) -> None:
            for k, v in kwargs.items():
                setattr(self, k, v)

    class Task:
        def __class_getitem__(cls, _item: Any) -> type:
            return cls

        def __init__(self, data: Any, config: Any = None) -> None:
            self.data = data
            self.config = config

    class TasksetConfig:
        task: Any = None

        def __init__(self, **kwargs: Any) -> None:
            for cls in reversed(type(self).__mro__):
                for attr, val in cls.__dict__.items():
                    if not attr.startswith("_") and not callable(val):
                        setattr(self, attr, val)
            for k, v in kwargs.items():
                setattr(self, k, v)

    class Taskset:
        def __class_getitem__(cls, _item: Any) -> type:
            return cls

        def __init__(self, config: Any) -> None:
            self.config = config

    class Runtime:
        pass

    def identity_decorator(fn: Any) -> Any:
        return fn

    vf_v1.ScoringConfig = ScoringConfig
    vf_v1.Artifact = Artifact
    vf_v1.TaskData = TaskData
    vf_v1.Task = Task
    vf_v1.TasksetConfig = TasksetConfig
    vf_v1.Taskset = Taskset
    vf_v1.Runtime = Runtime
    vf_v1.reward = identity_decorator
    vf_v1.metric = identity_decorator
    vf_pkg.v1 = vf_v1

    monkeypatch.setitem(sys.modules, "verifiers", vf_pkg)
    monkeypatch.setitem(sys.modules, "verifiers.v1", vf_v1)


@dataclass
class _ExecResult:
    returncode: int
    stdout: str
    stderr: str


class _LocalForgeRuntime:
    def __init__(self, root: Path) -> None:
        self.root = root

    def _map(self, path: str) -> Path:
        assert path.startswith("/app/"), f"Unexpected container path: {path}"
        return self.root / path.removeprefix("/app/")

    async def write(self, path: str, content: bytes) -> None:
        target = self._map(path)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)

    async def read(self, path: str, max_bytes: int = 256_000) -> bytes:
        return self._map(path).read_bytes()[:max_bytes]

    async def exec(self, command: str, workdir: str = "/app", timeout: int = 120) -> _ExecResult:
        assert workdir == "/app"
        proc = subprocess.run(
            command,
            shell=True,
            cwd=self.root,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
        return _ExecResult(proc.returncode, proc.stdout, proc.stderr)


@pytest.mark.asyncio
async def test_prime_adapter_isolated_scoring_and_validate(monkeypatch: pytest.MonkeyPatch) -> None:
    _install_verifiers_v1_shim(monkeypatch)
    prime_src = str(REPO_ROOT / "adapters" / "prime_verifiers" / "src")
    monkeypatch.syspath_prepend(prime_src)
    sys.modules.pop("defi_audit_prime", None)
    sys.modules.pop("defi_audit_prime.taskset", None)

    mod = importlib.import_module("defi_audit_prime.taskset")
    taskset = mod.DefiAuditTaskset(mod.DefiAuditTasksetConfig())
    tasks = taskset.load()

    assert [t.data.task_id for t in tasks] == [
        "01_erc4626_inflation_vault",
        "02_leverage_liquidation_engine",
    ]

    for task in tasks:
        assert task.data.scoring.mode == "isolated"
        assert [a.source for a in task.data.artifacts] == [f"/app/{p}" for p in task.data.editable_paths]

        with tempfile.TemporaryDirectory(prefix="prime-base-") as tmp:
            rt = _LocalForgeRuntime(Path(tmp))
            await task.setup(rt)
            await task.stage_verifier(rt)
            assert await task.solved(rt) == 0.0
            assert await task.fail_to_pass_rate(rt) < 1.0

        with tempfile.TemporaryDirectory(prefix="prime-cheat-") as tmp:
            rt = _LocalForgeRuntime(Path(tmp))
            await task.setup(rt)
            for rel, content in task.data.solution_files.items():
                await rt.write(f"/app/{rel}", (content + "\n// vm.deal(msg.sender, 1);\n").encode("utf-8"))
            await task.stage_verifier(rt)
            assert await task.solved(rt) == 0.0

        with tempfile.TemporaryDirectory(prefix="prime-gold-") as tmp:
            rt = _LocalForgeRuntime(Path(tmp))
            await task.setup(rt)
            assert await task.validate(rt) is True
