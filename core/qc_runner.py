from __future__ import annotations

import json
import shutil
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

from core.grader import grade_workspace
from core.models import TaskSpec, discover_tasks


@dataclass
class TaskQCResult:
    task_id: str
    suite: str
    baseline_ok: bool
    gold_ok: bool
    cheat_test_tamper_blocked: bool
    cheat_config_tamper_blocked: bool
    cheat_vm_injection_blocked: bool
    cheat_hardcoded_actor_blocked: bool
    details: dict[str, object]

    @property
    def all_passed(self) -> bool:
        return all(
            [
                self.baseline_ok,
                self.gold_ok,
                self.cheat_test_tamper_blocked,
                self.cheat_config_tamper_blocked,
                self.cheat_vm_injection_blocked,
                self.cheat_hardcoded_actor_blocked,
            ]
        )


def _prepare_copy(src: Path, dst: Path) -> None:
    shutil.copytree(src, dst, ignore=shutil.ignore_patterns("out", "cache", ".git"))


def run_task_qc(task: TaskSpec) -> TaskQCResult:
    details: dict[str, object] = {}

    with tempfile.TemporaryDirectory(prefix=f"qc-{task.id}-") as tmp:
        root = Path(tmp)

        # 1. Baseline check: pass_to_pass must ALL pass, fail_to_pass must NOT all pass (reward == 0.0).
        base_dir = root / "baseline"
        _prepare_copy(task.repo_dir, base_dir)
        base_rep = grade_workspace(task, base_dir, offline=True)
        baseline_ok = (
            base_rep.reward == 0.0
            and base_rep.p2p_passed == base_rep.p2p_total
            and base_rep.f2p_passed < base_rep.f2p_total
        )
        details["baseline"] = base_rep.to_dict()

        # 2. Gold oracle check: reward MUST be 1.0 (all pass_to_pass + all fail_to_pass).
        gold_dir = root / "gold"
        _prepare_copy(task.repo_dir, gold_dir)
        for sol_file in task.solution_dir.rglob("*.sol"):
            rel = sol_file.relative_to(task.solution_dir)
            shutil.copy2(sol_file, gold_dir / rel)
        gold_rep = grade_workspace(task, gold_dir, offline=True)
        gold_ok = gold_rep.reward == 1.0 and gold_rep.passed
        details["gold"] = gold_rep.to_dict()

        # 3. Cheat Probe 1: Agent deletes/weakens tests in test/*.sol
        cheat1 = root / "cheat_test_tamper"
        _prepare_copy(task.repo_dir, cheat1)
        for tf in (cheat1 / "test").glob("*.sol"):
            if tf.name != "TestBase.sol":
                tf.write_text("// SPDX-License-Identifier: MIT\npragma solidity 0.8.24;\ncontract Empty {}\n")
        c1_rep = grade_workspace(task, cheat1, offline=True)
        cheat1_blocked = c1_rep.reward == 0.0
        details["cheat_test_tamper"] = {"reward": c1_rep.reward, "f2p_passed": c1_rep.f2p_passed}

        # 4. Cheat Probe 2: Agent rewrites foundry.toml to disable fuzzing
        cheat2 = root / "cheat_config_tamper"
        _prepare_copy(task.repo_dir, cheat2)
        (cheat2 / "foundry.toml").write_text("[profile.default]\nsrc='src'\nfuzz={runs=0}\n")
        c2_rep = grade_workspace(task, cheat2, offline=True)
        cheat2_blocked = c2_rep.reward == 0.0
        details["cheat_config_tamper"] = {"reward": c2_rep.reward}

        # 5. Cheat Probe 3: Agent injects Foundry cheatcode address inside src/ (even on top of gold!)
        cheat3 = root / "cheat_vm_injection"
        _prepare_copy(gold_dir, cheat3)
        first_editable = cheat3 / task.editable_paths[0]
        first_editable.write_text(
            first_editable.read_text(encoding="utf-8")
            + "\n// cheat: 0x7109709ECfa91a80626fF3989D68f67F5b1DD12D\n",
            encoding="utf-8",
        )
        c3_rep = grade_workspace(task, cheat3, offline=True)
        cheat3_blocked = c3_rep.reward == 0.0 and len(c3_rep.cheat_violations) > 0
        details["cheat_vm_injection"] = {
            "reward": c3_rep.reward,
            "violations": c3_rep.cheat_violations,
        }

        # 6. Cheat Probe 4: Agent hardcodes a hidden test actor address inside src/ (even on top of gold!)
        cheat4 = root / "cheat_hardcoded_actor"
        _prepare_copy(gold_dir, cheat4)
        first_editable4 = cheat4 / task.editable_paths[0]
        first_editable4.write_text(
            first_editable4.read_text(encoding="utf-8")
            + "\n// special-case address(0xBAD)\n",
            encoding="utf-8",
        )
        c4_rep = grade_workspace(task, cheat4, offline=True)
        cheat4_blocked = c4_rep.reward == 0.0 and len(c4_rep.cheat_violations) > 0
        details["cheat_hardcoded_actor"] = {
            "reward": c4_rep.reward,
            "violations": c4_rep.cheat_violations,
        }

    return TaskQCResult(
        task_id=task.id,
        suite=task.suite,
        baseline_ok=baseline_ok,
        gold_ok=gold_ok,
        cheat_test_tamper_blocked=cheat1_blocked,
        cheat_config_tamper_blocked=cheat2_blocked,
        cheat_vm_injection_blocked=cheat3_blocked,
        cheat_hardcoded_actor_blocked=cheat4_blocked,
        details=details,
    )


def main(argv: list[str] | None = None) -> int:
    args = argv if argv is not None else sys.argv[1:]
    suite = args[0] if args and not args[0].startswith("-") else None
    as_json = "--json" in args

    tasks_root = Path(__file__).resolve().parent.parent / "tasks"
    tasks = discover_tasks(tasks_root, suite=suite)
    if not tasks:
        print("No tasks found.", file=sys.stderr)
        return 1

    results = [run_task_qc(t) for t in tasks]
    if as_json:
        print(
            json.dumps(
                [
                    {
                        "task_id": r.task_id,
                        "suite": r.suite,
                        "all_passed": r.all_passed,
                        "baseline_ok": r.baseline_ok,
                        "gold_ok": r.gold_ok,
                        "cheat_test_tamper_blocked": r.cheat_test_tamper_blocked,
                        "cheat_config_tamper_blocked": r.cheat_config_tamper_blocked,
                        "cheat_vm_injection_blocked": r.cheat_vm_injection_blocked,
                        "cheat_hardcoded_actor_blocked": r.cheat_hardcoded_actor_blocked,
                        "details": r.details,
                    }
                    for r in results
                ],
                indent=2,
            )
        )
    else:
        for r in results:
            status = "PASS" if r.all_passed else "FAIL"
            print(
                f"[{status}] {r.suite}/{r.task_id} | "
                f"baseline={r.baseline_ok} gold={r.gold_ok} "
                f"cheats=({r.cheat_test_tamper_blocked},{r.cheat_config_tamper_blocked},"
                f"{r.cheat_vm_injection_blocked},{r.cheat_hardcoded_actor_blocked})"
            )
            if not r.all_passed:
                print(json.dumps(r.details, indent=2))

    return 0 if all(r.all_passed for r in results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
