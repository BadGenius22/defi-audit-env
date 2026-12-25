from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any


@dataclass(frozen=True)
class TaskSpec:
    id: str
    suite: str
    title: str
    difficulty: str
    category: str
    prompt: str
    editable_paths: tuple[str, ...]
    pass_to_pass: tuple[str, ...]
    fail_to_pass: tuple[str, ...]
    root_dir: Path

    @property
    def repo_dir(self) -> Path:
        return self.root_dir / "repo"

    @property
    def verifier_dir(self) -> Path:
        return self.root_dir / "verifier"

    @property
    def solution_dir(self) -> Path:
        return self.root_dir / "solution"

    @classmethod
    def from_dir(cls, task_dir: Path) -> "TaskSpec":
        meta = json.loads((task_dir / "task.json").read_text(encoding="utf-8"))
        return cls(
            id=meta["id"],
            suite=meta["suite"],
            title=meta["title"],
            difficulty=meta["difficulty"],
            category=meta["category"],
            prompt=meta["prompt"],
            editable_paths=tuple(meta["editable_paths"]),
            pass_to_pass=tuple(meta["pass_to_pass"]),
            fail_to_pass=tuple(meta["fail_to_pass"]),
            root_dir=task_dir.resolve(),
        )


@dataclass
class GradeReport:
    task_id: str
    reward: float
    passed: bool
    f2p_passed: int
    f2p_total: int
    p2p_passed: int
    p2p_total: int
    cheat_violations: list[str] = field(default_factory=list)
    test_results: dict[str, bool] = field(default_factory=dict)
    error: str | None = None
    raw_stderr: str = ""

    def to_dict(self) -> dict[str, Any]:
        return {
            "task_id": self.task_id,
            "reward": self.reward,
            "passed": self.passed,
            "f2p_passed": self.f2p_passed,
            "f2p_total": self.f2p_total,
            "p2p_passed": self.p2p_passed,
            "p2p_total": self.p2p_total,
            "cheat_violations": self.cheat_violations,
            "test_results": self.test_results,
            "error": self.error,
        }


def discover_tasks(tasks_root: Path, suite: str | None = None) -> list[TaskSpec]:
    suites = [tasks_root / suite] if suite else sorted(p for p in tasks_root.iterdir() if p.is_dir())
    found: list[TaskSpec] = []
    for suite_dir in suites:
        if not suite_dir.is_dir():
            continue
        for task_json in sorted(suite_dir.glob("*/task.json")):
            found.append(TaskSpec.from_dir(task_json.parent))
    return found
