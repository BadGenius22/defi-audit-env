from __future__ import annotations

import importlib
import shutil
import subprocess
import sys
import tempfile
import types
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import pytest

from core.anti_cheat import scan_solidity_source, validate_and_read_editable_files
from core.grader import grade_workspace
from core.models import TaskSpec, discover_tasks
from core.qc_runner import run_task_qc

REPO_ROOT = Path(__file__).resolve().parent.parent
TASKS_ROOT = REPO_ROOT / "tasks"

EXPECTED_TASK_IDS = [
    "01_daily_redeem_griefing",
    "02_per_collateral_oracle_staleness",
    "03_rate_limiter_retroactive_decay",
]


def test_anti_cheat_allows_clean_solidity() -> None:
    clean = """
    // SPDX-License-Identifier: MIT
    pragma solidity 0.8.24;
    contract Guard {
        uint256 public total;
        function add(uint256 amount) external {
            total += amount;
        }
    }
    """
    assert scan_solidity_source("src/Guard.sol", clean) == []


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
    assert [t.id for t in public_tasks] == EXPECTED_TASK_IDS

    for task in public_tasks:
        result = run_task_qc(task)
        assert result.all_passed, f"QC failed for {task.suite}/{task.id}: {result.details}"


def _grade_on_gold_with_overrides(task_id: str, overrides: dict[str, str]):
    spec = TaskSpec.from_dir(TASKS_ROOT / "public_prime" / task_id)
    with tempfile.TemporaryDirectory(prefix=f"trap-{task_id}-") as tmp:
        ws = Path(tmp) / "repo"
        shutil.copytree(spec.repo_dir, ws, ignore=shutil.ignore_patterns("out", "cache", ".git"))
        for sol_file in spec.solution_dir.rglob("*.sol"):
            rel = sol_file.relative_to(spec.solution_dir)
            shutil.copy2(sol_file, ws / rel)
        for rel, content in overrides.items():
            (ws / rel).write_text(content, encoding="utf-8")
        return grade_workspace(spec, ws)


def test_task01_rejects_tempting_net_flow_mint_allowance_fix() -> None:
    spec = TaskSpec.from_dir(TASKS_ROOT / "public_prime" / "01_daily_redeem_griefing")
    mint_src = (spec.repo_dir / "src" / "StableMintDesk.sol").read_text(encoding="utf-8").replace(
        "stable.mint(msg.sender, amount);",
        "stable.mint(msg.sender, amount);\n        redeemDesk.creditDailyMint(amount);",
    )
    redeem_src = (spec.repo_dir / "src" / "StableRedeemDesk.sol").read_text(encoding="utf-8")
    redeem_src = redeem_src.replace(
        "mapping(uint256 => uint256) public instantRedeemedByDay;",
        "mapping(uint256 => uint256) public instantRedeemedByDay;\n    mapping(uint256 => uint256) public mintedByDay;",
    ).replace(
        "function currentDay() public view returns (uint256) {",
        "function creditDailyMint(uint256 amt) external {\n        require(msg.sender == mintDesk, 'ONLY_MINT');\n        mintedByDay[currentDay()] += amt;\n    }\n\n    function currentDay() public view returns (uint256) {",
    ).replace(
        "if (used + amount <= dailyInstantCap && collateral.balanceOf(address(this)) >= amount) {",
        "if (used + amount <= dailyInstantCap + mintedByDay[day] && collateral.balanceOf(address(this)) >= amount) {",
    )
    rep = _grade_on_gold_with_overrides(
        "01_daily_redeem_griefing",
        {"src/StableMintDesk.sol": mint_src, "src/StableRedeemDesk.sol": redeem_src},
    )
    assert rep.reward == 0.0, f"Net-flow shortcut should fail: {rep.to_dict()}"


def test_task02_rejects_tempting_feed_keyed_staleness_fix() -> None:
    spec = TaskSpec.from_dir(TASKS_ROOT / "public_prime" / "02_per_collateral_oracle_staleness")
    base_reg = (spec.repo_dir / "src" / "PriceFeedRegistry.sol").read_text(encoding="utf-8")
    # Leaving the plausible feed-keyed registry untouched while fixing handlers must fail shared-feed test.
    rep = _grade_on_gold_with_overrides(
        "02_per_collateral_oracle_staleness",
        {"src/PriceFeedRegistry.sol": base_reg},
    )
    assert rep.reward == 0.0, f"Feed-keyed registry should fail: {rep.to_dict()}"

    # Fixing only redeemFor/quoteRedeemPrice while leaving _readSettlementPrice18 on defaultMaxStaleness must fail.
    gold_redeem = (spec.solution_dir / "src" / "RedeemHandler.sol").read_text(encoding="utf-8")
    partial_redeem = gold_redeem.replace(
        "return _readFeedPrice18(registry.collateralFeed(collateral), registry.maxStalenessFor(collateral));",
        "return _readFeedPrice18(registry.collateralFeed(collateral), registry.defaultMaxStaleness());",
    )
    rep_partial = _grade_on_gold_with_overrides(
        "02_per_collateral_oracle_staleness",
        {"src/RedeemHandler.sol": partial_redeem},
    )
    assert rep_partial.reward == 0.0, f"Partial RedeemHandler fix should fail: {rep_partial.to_dict()}"


def test_task03_rejects_tempting_wipe_and_timestamp_only_fixes() -> None:
    spec = TaskSpec.from_dir(TASKS_ROOT / "public_prime" / "03_rate_limiter_retroactive_decay")
    base_reg = (spec.repo_dir / "src" / "QuotaRegistry.sol").read_text(encoding="utf-8")

    naive_wipe = base_reg.replace(
        "bucket.limit = newLimit;\n        bucket.window = newWindow;",
        "bucket.amountInFlight = 0;\n        bucket.lastUpdated = block.timestamp;\n        bucket.limit = newLimit;\n        bucket.window = newWindow;",
    )
    rep_wipe = _grade_on_gold_with_overrides(
        "03_rate_limiter_retroactive_decay", {"src/QuotaRegistry.sol": naive_wipe}
    )
    assert rep_wipe.reward == 0.0, f"Naive wipe should fail: {rep_wipe.to_dict()}"

    ts_only = base_reg.replace(
        "bucket.limit = newLimit;\n        bucket.window = newWindow;",
        "bucket.lastUpdated = block.timestamp;\n        bucket.limit = newLimit;\n        bucket.window = newWindow;",
    )
    rep_ts = _grade_on_gold_with_overrides(
        "03_rate_limiter_retroactive_decay", {"src/QuotaRegistry.sol": ts_only}
    )
    assert rep_ts.reward == 0.0, f"Timestamp-only stamp should fail: {rep_ts.to_dict()}"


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

    assert [t.data.task_id for t in tasks] == EXPECTED_TASK_IDS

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

        with tempfile.TemporaryDirectory(prefix="prime-oversize-") as tmp:
            rt = _LocalForgeRuntime(Path(tmp))
            await task.setup(rt)
            first_rel = task.data.editable_paths[0]
            base_content = task.data.solution_files.get(first_rel, task.data.repo_files[first_rel])
            padded = ("// " + "A" * 260_000 + "\n") + base_content + "\n// vm.deal(msg.sender, 1);\n"
            await rt.write(f"/app/{first_rel}", padded.encode("utf-8"))
            await task.stage_verifier(rt)
            assert await task.solved(rt) == 0.0

        with tempfile.TemporaryDirectory(prefix="prime-gold-") as tmp:
            rt = _LocalForgeRuntime(Path(tmp))
            await task.setup(rt)
            assert await task.validate(rt) is True
