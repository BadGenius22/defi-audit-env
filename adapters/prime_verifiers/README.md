# defi-audit-prime (Prime Intellect `verifiers v1`)

Contamination-free DeFi smart contract security RL environments packaged for Prime Intellect's Environments Hub (`verifiers v1`).

## Key Design Choices
- **Isolated Grading (`ScoringConfig(mode="isolated")`)**: Only declared `editable_paths` (e.g., `src/QuotaMath.sol`, `src/QuotaRegistry.sol`, `src/BridgeGateway.sol`) are extracted from the solver sandbox into a clean grading container. Modifying `test/` or `foundry.toml` has zero effect on scoring.
- **Hidden Verifiers**: Private exploit, trap-rejection, and fuzz test suites are bundled via `importlib.resources` and staged only during `stage_verifier()` inside the grading sandbox.
- **Anti-Cheat Scanning**: Rejects Foundry `hevm` cheatcodes, `forge-std` imports, or hardcoded test-actor addresses inside production `src/` contracts.
- **Offline Determinism**: Uses zero `forge-std` git dependencies and pre-cached `solc 0.8.24`.

## Usage
```bash
# Build & push the base Foundry image first (from repo root):
docker build -f docker/Dockerfile.foundry -t ghcr.io/<your-user>/defi-audit-foundry:0.1.0 .
docker push ghcr.io/<your-user>/defi-audit-foundry:0.1.0

# Install locally and push to Prime Intellect Environments Hub:
cd adapters/prime_verifiers
uv pip install -e .
prime env push
```
