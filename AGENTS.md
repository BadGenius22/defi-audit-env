# Agent Guidelines for `defi-audit-env`

This repository hosts contamination-free DeFi smart contract security RL tasks and an isolated Foundry grading harness for **Prime Intellect (`verifiers v1` / Environments Hub)**.

Follow these rules on every change or new task in this repository.

## 1. Task Design Standards (Start Hard From Day One)

- **Real bug classes only:** Every task must be grounded in real audited smart contract security failure modes (never invented toy bugs). Re-implement everything from scratch in original synthetic Solidity `0.8.24` with zero copied third-party code or source protocol names.
- **Multi-contract architecture:** Every task must span multiple interacting contracts (typically 2 to 4 files in `src/`) with realistic cross-contract state coupling. Do not ship single-file, single-bug tasks.
- **Stack real interacting traps:** Include secondary bugs and tempting-shortcut traps (for example naive net-flow capping, feed-keyed mappings that leak across shared feeds, duplicate validation paths, or 512-bit overflow edge cases) rather than empty stub giveaways.
- **Symptom-only prompts:** Write `task.json` prompts as operational incident reports stating observable symptoms and required protocol invariants. Never leak root causes, internal helper names, or fixes.
- **Offline determinism:** Use zero external git dependencies (no `forge-std`). All tests must compile and run cleanly with `forge test --offline` using Solidity `0.8.24`.

## 2. Verification & Calibration Requirements

Before committing or pushing any new or modified task:

1. **6-point QC:** Run `python3 -m core.qc_runner` and confirm `baseline=True gold=True cheats=(True,True,True,True)` on every task.
2. **Full pytest suite + trap checks:** Run `pytest -v`. Every new task must include at least one automated tempting-wrong-fix test in `tests/test_qc_and_adapters.py` proving naive AI shortcuts score `0.0`.
3. **Wheel packaging check:** Verify `uv build --wheel` inside `adapters/prime_verifiers` cleanly bundles all `tasks/public_prime/` Solidity files and `task.json` specs.
4. **Blind difficulty calibration:** Stage clean `repo/` copies (no `solution/`, `verifier/`, or `task.json`) in a temp directory, run blind weak-model (`flash_lite`) and stronger-model (`flash`) evals, inspect every failure diff to ensure failures are genuine security/math errors (not unclear specs), and remove the temp directory afterward.

## 3. Repository Hygiene & Style

- **Strict scope:** Keep this repository strictly focused on Prime Intellect (`verifiers v1`). Never include references to other RL platforms, private client work, employer names, or real source protocol/audit-firm names.
- **Plain English, no em-dashes:** Keep READMEs, docs, and prompts in plain, direct English with zero em-dashes.
- **Pre-push check:** Run a leak scan across all tracked files before pushing to `origin main`.
