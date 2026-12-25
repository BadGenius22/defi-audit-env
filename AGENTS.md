# Agent Guidelines for `defi-audit-env`

This repository hosts contamination-free DeFi smart contract security RL tasks and an isolated Foundry grading harness for **Prime Intellect (`verifiers v1` / Environments Hub)**.

Follow these rules on every change or new task in this repository.

## 1. Task Design Standards (Start Hard From Day One)

- **HARD RULE - Real published Critical & High audit findings only (zero exceptions):** Every single vulnerability in every new task and every hardening pass MUST come from a real published **Critical or High severity** smart contract audit finding (verified before writing code; do not pad tasks with Low findings or synthetic bugs). Re-implement everything from scratch in original synthetic Solidity `0.8.24` with zero copied third-party code or source protocol names.
- **Multi-contract architecture:** Every task must span multiple interacting contracts with realistic cross-contract state coupling. For frontier-grade tasks, scale to 1,200+ LOC across 8 to 10 contracts/libraries where 60% to 85% is clean production plumbing.
- **Stack real interacting traps:** Include secondary bugs and tempting-shortcut traps (for example naive net-flow capping, feed-keyed mappings that leak across shared feeds, duplicate validation paths, or 512-bit overflow edge cases) rather than empty stub giveaways.
- **Never use `via_ir = true`:** Always split large Solidity functions into clean internal helpers to avoid stack-too-deep errors. Never enable `via_ir = true` in `foundry.toml`.
- **True zero-hint prompts:** Write `task.json` prompts as high-level audit scopes or operational summaries stating protocol architecture and overall invariants. Never give a 1-bullet-per-bug checklist or slip parenthetical edge-case spoilers into prompts.
- **Offline determinism + stateful fuzzing:** Use zero external git dependencies (no `forge-std`). All tests must compile and run cleanly with `forge test --offline` using Solidity `0.8.24`, combining targeted exploit verifiers with hidden Foundry stateful invariant fuzzers (`invariant_*`).

## 2. Verification & Calibration Requirements

Before committing or pushing any new or modified task:

1. **6-point QC:** Run `python3 -m core.qc_runner` and confirm `baseline=True gold=True cheats=(True,True,True,True)` on every task.
2. **Full pytest suite + trap checks:** Run `pytest -v`. Every new task must include at least one automated tempting-wrong-fix test in `tests/test_qc_and_adapters.py` proving naive AI shortcuts score `0.0`.
3. **Wheel packaging check:** Verify `uv build --wheel` inside `adapters/prime_verifiers` cleanly bundles all `tasks/public_prime/` Solidity files and `task.json` specs.
4. **Blind empirical calibration:** Stage clean `repo/` copies (no `solution/`, `verifier/`, or `task.json`) in a temp directory, run blind calibration with `deepseek-flash` (`reasoning_effort="max"`, `max_tokens=65536`, `finish=length` continuation recovery), inspect every failure to confirm genuine security/math misses rather than unclear specs, and remove the temp directory afterward.

## 3. Repository Hygiene & Style

- **Strict scope:** Keep this repository strictly focused on Prime Intellect (`verifiers v1`). Never include references to other RL platforms, private client work, employer names, or real source protocol/audit-firm names.
- **Plain English, no em-dashes:** Keep READMEs, docs, and prompts in plain, direct English with zero em-dashes.
- **Pre-push check:** Run a leak scan across all tracked files before pushing to `origin main`.
