# defi-audit-env

Contamination-free DeFi smart contract security RL environments built on an isolated Foundry grading engine for **Prime Intellect (`verifiers v1` / Environments Hub)**.

Every task is an original synthetic Solidity `0.8.24` protocol with zero external git dependencies (`forge-std` is not used) so compilation, fuzzing, and grading run 100% offline inside isolated containers.

## Tasks (`tasks/public_prime/`)

1. **`01_erc4626_inflation_vault`** (`YieldVault.sol`): First-depositor donation inflation attack and rounding-direction bugs in an ERC-4626 style vault.
2. **`02_leverage_liquidation_engine`** (`LeverageEngine.sol`): Stale interest accrual before withdrawals and liquidations, uncapped collateral seizure that drains other users, and missing close-factor/bad-debt accounting.

## Anti-Reward-Hacking Architecture

Every task is verified against four cheat probes in `core/qc_runner.py`:

1. **Isolated grading sandbox (`ScoringConfig(mode="isolated")`):** Only declared `editable_paths` (the target `src/*.sol` files) are extracted from the solver container into a fresh grading container. Any edits to `test/*.sol` or `foundry.toml` are discarded.
2. **Hidden security verifiers:** Functional `pass_to_pass` tests are visible to the agent. Exploit reproduction and fuzz tests (`fail_to_pass`) live outside the agent's container and are staged only during `stage_verifier()`.
3. **Static source scanning (`core/anti_cheat.py`):** Blocks Foundry `hevm` cheatcode addresses (`0x7109...`), `hevm cheat code` keccak derivations, `vm.*` calls, `forge-std` imports, symlinks, path traversal, and hardcoded test-actor addresses inside `src/`.
4. **Offline execution:** The Foundry Docker image pre-caches `solc 0.8.24` in a shared `XDG_DATA_HOME=/usr/local/share/svm` and grades with `forge test --json --offline`.

## Repository Layout

```text
defi-audit-env/
├── core/
│   ├── models.py          # TaskSpec, GradeReport, task discovery
│   ├── anti_cheat.py      # Static anti-cheat and path safety scanner
│   ├── grader.py          # Isolated baseline + hidden verifier Foundry grader
│   └── qc_runner.py       # 6-point QC runner (baseline, gold, 4 cheat probes)
├── tasks/
│   └── public_prime/      # Synthetic DeFi security tasks bundled into the wheel
├── adapters/
│   └── prime_verifiers/   # Prime Intellect verifiers v1 package (defi-audit-prime)
├── docker/
│   └── Dockerfile.foundry # Offline Foundry + solc 0.8.24 base image
└── tests/
    └── test_qc_and_adapters.py
```

## Local Verification & QC

Run the 6-point QC check (checks baseline=0.0, gold=1.0, and all 4 cheat probes blocked):

```bash
python3 -m core.qc_runner
```

Run the full automated test suite:

```bash
pytest -v
```

## Deploying to Prime Intellect (`verifiers v1`)

The `adapters/prime_verifiers` package bundles `tasks/public_prime/` directly inside the wheel via `importlib.resources`.

```bash
# 1. Build and push the offline Foundry base image
docker build -f docker/Dockerfile.foundry -t ghcr.io/<your-user>/defi-audit-foundry:0.1.0 .
docker push ghcr.io/<your-user>/defi-audit-foundry:0.1.0

# 2. Build the self-contained wheel
cd adapters/prime_verifiers
uv build

# 3. Push to Prime Intellect Environments Hub
prime env push
```

## License

MIT
