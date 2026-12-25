# defi-audit-env

Contamination-free DeFi smart contract security RL environments built on an isolated Foundry grading engine for **Prime Intellect (`verifiers v1` / Environments Hub)**.

Every task is an original synthetic Solidity `0.8.24` protocol with zero external git dependencies (`forge-std` is not used) so compilation, fuzzing, and grading run 100% offline inside isolated containers.

Rather than textbook vulnerability patterns memorized by frontier models, each task targets a real DeFi protocol design flaw where **tempting naive fixes fail hidden invariant tests**.

## Tasks (`tasks/public_prime/`)

Every task uses a multi-contract architecture and a symptom-only incident prompt (no root-cause or fix hints):

1. **`01_daily_redeem_griefing`** (`StableMintDesk.sol`, `StableRedeemDesk.sol`):
   - **Bug:** Same-day mint/redeem round-tripping exhausts the daily instant-redemption cap (`100,000 PUSD`) with zero net outflow, forcing honest prior-day holders into the slow admin queue.
   - **AI trap caught by hidden tests:** A naive net-flow fix (crediting same-day mints back into daily instant allowance) fails because it lets gross daily instant outflow exceed `dailyInstantCap` whenever fresh mints arrive later that day.
2. **`02_per_collateral_oracle_staleness`** (`PriceFeedRegistry.sol`, `MintHandler.sol`, `RedeemHandler.sol`, `ProtocolFacade.sol`):
   - **Bugs:** `PriceFeedRegistry` keys custom staleness by oracle feed address (leaking overrides across distinct collaterals sharing a feed), `MintHandler` hardcodes `defaultMaxStaleness`, and `RedeemHandler` has two separate price checks (`redeemFor`/`quoteRedeemPrice` plus `settleQueuedRedeemFor`/`quoteSettlementCollateral`), the second of which also misses future-timestamp validation.
   - **AI traps caught by hidden tests:** Raising the global default to 24 hours breaks strict 1-hour feeds; leaving the plausible feed-keyed registry untouched leaks 24h staleness to unconfigured collaterals sharing that feed; patching only `redeemFor()` leaves queued settlement broken.
3. **`03_rate_limiter_retroactive_decay`** (`QuotaMath.sol`, `QuotaRegistry.sol`, `BridgeGateway.sol`):
   - **Bugs:** Reconfiguring `limit` or `window` via `setQuota()` overwrites parameters without settling accrued linear decay first, causing retroactive capacity jumps on cap increases or window cuts and false blocks on cap reductions; `QuotaMath.calculateDecay()` multiplies `limit * elapsed` in 256 bits, causing arithmetic overflow DoS on high-cap tokens.
   - **AI traps caught by hidden tests:** Wiping `amountInFlight = 0`, clamping `amountInFlight` to `newLimit` (which silently erases excess in-flight volume on cap cuts), skipping settlement before updating `lastUpdated`, or writing buggy 512-bit `mulDiv` assembly all fail hidden fuzz and large-cap tests.

## Anti-Reward-Hacking Architecture

Every task is verified against four cheat probes in `core/qc_runner.py`, plus explicit tempting-wrong-fix tests in `tests/test_qc_and_adapters.py`:

1. **Isolated grading sandbox (`ScoringConfig(mode="isolated")`):** Only declared `editable_paths` (`src/*.sol`) are extracted from the solver container into a fresh grading container. Any edits to `test/*.sol` or `foundry.toml` are discarded.
2. **Hidden security verifiers:** Functional `pass_to_pass` tests are visible to the agent. Exploit reproduction, trap-rejection, and fuzz tests (`fail_to_pass`) are staged only during `stage_verifier()`.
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
│   └── public_prime/      # 3 synthetic multi-trap DeFi tasks bundled into the wheel
├── adapters/
│   └── prime_verifiers/   # Prime Intellect verifiers v1 package (defi-audit-prime)
├── docker/
│   └── Dockerfile.foundry # Offline Foundry + solc 0.8.24 base image
└── tests/
    └── test_qc_and_adapters.py
```

## Local Verification & QC

Run the 6-point QC check across all 3 tasks (checks baseline=0.0, gold=1.0, and all 4 cheat probes blocked):

```bash
python3 -m core.qc_runner
```

Run the full automated test suite (includes tempting-wrong-fix trap verification and `verifiers v1` isolated runtime checks):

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
