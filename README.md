# defi-audit-env

Contamination-free DeFi smart contract security RL environments built on an isolated Foundry grading engine for **Prime Intellect (`verifiers v1` / Environments Hub)**.

Every task is an original synthetic Solidity `0.8.24` protocol with zero external git dependencies (`forge-std` is not used, zero `via_ir`) so compilation, fuzzing, and grading run 100% offline inside isolated containers.

All 3 tasks follow the V4 frontier standard: **9 to 11 contracts per task** (650 to 800+ LOC with 60%+ clean production plumbing), **true zero-hint audit-contest prompts**, multi-bug exploit verifiers, and **hidden 1,600-call Foundry stateful invariant fuzzers (`invariant_*`)** where tempting naive fixes fail.

## Tasks (`tasks/public_prime/`)

| Task | Contracts / LOC | Core Vulnerability Classes | Hidden Verifier |
| :--- | :--- | :--- | :--- |
| `01_daily_redeem_griefing` | 9 files / 678 LOC | Same-day `directMint()` and `mintFor()` cap griefing without weakening gross daily instant cap, `DeskRouter.routeRedeem()` bypassing same-day tracking and trapping queued settlements, `StableRedeemDesk` failing to reserve collateral for unsettled queued liabilities, `ReserveBufferVault.totalAssets()` omitting `deployedToDesk` (share dilution) | 9 exploit/fuzz tests + `StableDeskInvariantTest` |
| `02_per_collateral_oracle_staleness` | 11 files / 800 LOC | Feed-keyed staleness registry leaking overrides across collaterals sharing a feed, hardcoded `defaultMaxStaleness` across mint/redeem/settlement paths, future-timestamp bypass in `_readSettlementPrice18()`, 18-decimal assumption breaking 6-decimal collaterals, `deprecateCollateral()` bricking redemptions/settlements, `ProtocolRouter.swapCollateral()` unit-mismatch slippage and mixed-decimal preview | 8 exploit tests + `OracleProtocolInvariantTest` |
| `03_rate_limiter_retroactive_decay` | 10 files / 688 LOC | `QuotaRegistry.setQuota()` overwriting `limit`/`window` without settling active decay (distorting capacity and sentinel transitions), 256-bit `limit * elapsed` overflow in `QuotaMath.calculateDecay()`, `BridgeTokenPool.releaseFromBridge()` mutating the outbound bucket instead of inbound, `sweepFees()` draining locked principal, floor-division dust fee bypass, `refundFailedBridge()` missing replay protection and `totalLocked` decrement | 8 exploit/fuzz tests + `BridgeQuotaInvariantTest` |

## Empirical Blind Calibration (`deepseek-flash`, `reasoning_effort=max`, `max_tokens=65536`)

All evaluations run blind with zero access to hidden verifiers or gold solutions (20-turn tool budget, true zero-hint prompts):

| Suite Version | `deepseek-flash (max)` Pass Rate | Notes |
| :--- | :--- | :--- |
| V3 Prime (2 to 4 contracts, hinted incident bullets) | **3/3 (100.0%)** | Saturated for reasoning models |
| **V4 Prime (9 to 11 contracts, zero-hint, stateful fuzzers)** | **1/3 (33.3%)** | Every failure audited and confirmed as a genuine bug or coding error (zero unfair specs) |

Per-task V4 blind results (`deepseek-flash (max)`):
- `01_daily_redeem_griefing`: `1.00` (`10/10 f2p`, `3/3 p2p`, 20 turns, 68k reasoning tokens) - solved all 5 vulnerabilities using per-amount same-day seasoning and reserve tracking.
- `02_per_collateral_oracle_staleness`: `0.00` (`0/9 f2p`, 20 turns, 21k reasoning tokens) - exhausted 20-turn budget and left a compilation error in `OracleLens.sol`.
- `03_rate_limiter_retroactive_decay`: `0.00` (`8/9 f2p`, `2/2 p2p`, 20 turns, 34k reasoning tokens) - deleted `if (elapsed >= bucket.window) return 0;` in `_currentInFlight()`, introducing a permanent-DoS bug where routes can never recover after a limit reduction.

## Anti-Reward-Hacking Architecture

Every task is verified against four cheat probes in `core/qc_runner.py`, plus explicit tempting-wrong-fix tests in `tests/test_qc_and_adapters.py`:

1. **Isolated grading sandbox (`ScoringConfig(mode="isolated")`):** Only declared `editable_paths` (`src/*.sol`) are extracted from the solver container into a fresh grading container. Any edits to `test/*.sol` or `foundry.toml` are discarded.
2. **Hidden security verifiers and stateful invariant fuzzers:** Functional `pass_to_pass` tests are visible to the agent. Exploit reproduction, trap-rejection, fuzz, and stateful `invariant_*` tests (`fail_to_pass`) are staged only during `stage_verifier()`.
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
│   └── public_prime/      # 3 V4 multi-contract DeFi tasks bundled into the wheel
├── adapters/
│   └── prime_verifiers/   # Prime Intellect verifiers v1 package (defi-audit-prime)
├── docker/
│   └── Dockerfile.foundry # Offline Foundry + solc 0.8.24 base image
└── tests/
    └── test_qc_and_adapters.py
```

## Local Verification & QC

```bash
python3 -m core.qc_runner
python3 -m pytest -v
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
