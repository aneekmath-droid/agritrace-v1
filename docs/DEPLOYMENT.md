# AgriTrace V1 - Phase 7 Deployment Runbook

## 1. Scope & safety notice

- **Scope:** Phase 7 covers deployment preparation, continuous integration dry-runs, and Sepolia testnet deployment for pilot validation and operational drills.
- **Mainnet boundary:** Mainnet deployment, frontend applications, and V2 features are **NOT authorized and NOT started**.
- **Safety disclaimer:** The AgriTrace V1 contracts have undergone static analysis (Slither 0.11.6), stateful invariant testing, fuzz testing, and mutation testing (84.9% score), with finding F-01 remediated and verified. However, **no external third-party security audit has been performed**. Do not deploy with real economic value or make compliance/certification claims based on this release.

---

## 2. Pre-deployment checklist

Ensure all items are verified prior to running deployment scripts:

1. **Governance multisig:** A dedicated Safe multisig (e.g. 2-of-3 or 3-of-5) must be set up on the target network to receive the `DEFAULT_ADMIN_ROLE`. Never use an EOA for governance in production or shared testnets.
2. **Deployer EOA:** A dedicated deployer wallet funded with sufficient Sepolia ETH to cover gas for contract deployments. The deployer only submits deployment transactions and retains no administrative or operational privileges.
3. **Admin transfer delay:** `ADMIN_DELAY` must be at least `86400` seconds (1 day, enforced on-chain by `IdentityRegistry.MIN_ADMIN_DELAY`). Recommended testnet delay: 86400 seconds (1 day).
4. **RPC endpoint:** A reliable Sepolia JSON-RPC URL (via Alchemy, Infura, QuickNode, or a private node).
5. **Etherscan verification:** A valid Etherscan API key to enable contract source code verification during deployment broadcast.
6. **Pinned toolchain:** Verify local environment matches project pins:
   - Foundry `v1.9.0`
   - Solidity compiler `solc 0.8.28` (EVM cancun, optimizer enabled with 200 runs)

---

## 3. Local & CI Anvil dry-run

Before broadcasting to Sepolia, execute a full dry-run using a local Anvil instance:

### Start local node
```bash
anvil --silent &
ANVIL_PID=$!
trap "kill $ANVIL_PID 2>/dev/null || true" EXIT
```

### Deploy contracts
Use Anvil default account #0 as deployer and account #1 as temporary test governance:
```bash
GOVERNANCE="0x70997970C51812dc3A010C7d01b50e0d17dc79C8" \
ADMIN_DELAY=86400 \
forge script script/Deploy.s.sol \
  --rpc-url http://127.0.0.1:8545 \
  --broadcast \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
```

### Validate deployment state
Extract contract addresses from the broadcast artifact and run the post-deployment checker:
```bash
REGISTRY=$(jq -r '.transactions[] | select(.contractName == "IdentityRegistry") | .contractAddress' broadcast/Deploy.s.sol/31337/run-latest.json)
CORE=$(jq -r '.transactions[] | select(.contractName == "ProvenanceCore") | .contractAddress' broadcast/Deploy.s.sol/31337/run-latest.json)

REGISTRY="$REGISTRY" \
CORE="$CORE" \
EXPECTED_GOVERNANCE="0x70997970C51812dc3A010C7d01b50e0d17dc79C8" \
EXPECTED_MIN_DELAY=86400 \
forge script script/PostDeployCheck.s.sol \
  --rpc-url http://127.0.0.1:8545
```

---

## 4. Sepolia broadcast & verification

Deploy `IdentityRegistry` followed by `ProvenanceCore` using `script/Deploy.s.sol`:

```bash
GOVERNANCE="<SAFE_MULTISIG_ADDRESS>" \
ADMIN_DELAY=86400 \
forge script script/Deploy.s.sol \
  --rpc-url "$SEPOLIA_RPC_URL" \
  --broadcast \
  --verify \
  --etherscan-api-key "$ETHERSCAN_API_KEY" \
  --private-key "$DEPLOYER_PRIVATE_KEY"
```

Deployment order is deterministic and enforced by `Deploy.s.sol`:
1. `IdentityRegistry(delay, governance)` is deployed first.
2. `ProvenanceCore(registry)` is deployed second, binding immutably to the newly created registry.
3. On-chain sanity assertions verify that governance matches, the registry link is set, and core is unpaused.

---

## 5. Post-deployment verification

Run `script/PostDeployCheck.s.sol` to perform a non-broadcasting, read-only audit of deployed contract state:

```bash
REGISTRY="<DEPLOYED_REGISTRY_ADDRESS>" \
CORE="<DEPLOYED_CORE_ADDRESS>" \
EXPECTED_GOVERNANCE="<SAFE_MULTISIG_ADDRESS>" \
EXPECTED_MIN_DELAY=86400 \
forge script script/PostDeployCheck.s.sol \
  --rpc-url "$SEPOLIA_RPC_URL"
```

The script verifies:
- `REGISTRY` and `CORE` contain deployed bytecode.
- `registry.defaultAdmin()` equals `EXPECTED_GOVERNANCE`.
- `registry.defaultAdminDelay()` is greater than or equal to `EXPECTED_MIN_DELAY`.
- `core.registry()` points immutably to `REGISTRY`.
- `core.paused()` is `false`.
- **F-01 separation:** `EXPECTED_GOVERNANCE` holds no operational roles (`PRODUCER_ROLE`, `LAB_ROLE`, `PACKAGER_ROLE`, `AUDITOR_ROLE`) and is not registered as a participant (`getParticipant(governance).registered == false`).

---

## 6. Operational F-01 actor onboarding policy

To maintain the architectural invariant enforced by finding F-01:
- **Strict separation:** The governance multisig (`DEFAULT_ADMIN_ROLE`) must **never** be registered as a participant or granted operational roles. `IdentityRegistry.sol` strictly reverts if an admin is registered (`AdminCannotBeParticipant`).
- **Dedicated role wallets:**
  - **Producers (`PRODUCER_ROLE`):** Dedicated wallet(s) for batch creation and initial custody holding.
  - **Laboratories (`LAB_ROLE`):** Dedicated wallet(s) for submitting test reports (cannot hold custody or batches).
  - **Packagers (`PACKAGER_ROLE`):** Dedicated wallet(s) for packaging passed batches and holding custody.
  - **Auditors (`AUDITOR_ROLE`):** At least **two** independent auditor addresses must be onboarded to satisfy separation of duties (the auditor opening a dispute or imposing a hold cannot resolve or lift it).
- **Onboarding steps (executed via Safe multisig):**
  1. Register participant: `IdentityRegistry.registerParticipant(account, credentialDigest, credentialURI, validUntil)`
  2. Grant operational role: `IdentityRegistry.grantRole(role, account)`

---

## 7. Deployment record template

Record all relevant artifacts upon completing deployment:

| Field | Value |
|---|---|
| **Network / Chain ID** | Sepolia (11155111) |
| **Deployment Timestamp (UTC)** | YYYY-MM-DDTHH:MM:SSZ |
| **Deployer EOA** | `0x...` |
| **Governance Safe Address** | `0x...` |
| **IdentityRegistry Address** | `0x...` |
| **IdentityRegistry Tx Hash** | `0x...` |
| **IdentityRegistry Etherscan URL** | `https://sepolia.etherscan.io/address/0x...#code` |
| **ProvenanceCore Address** | `0x...` |
| **ProvenanceCore Tx Hash** | `0x...` |
| **ProvenanceCore Etherscan URL** | `https://sepolia.etherscan.io/address/0x...#code` |
| **Admin Transfer Delay** | `86400` seconds |
| **PostDeployCheck Status** | PASS (`F-01 separation : OK`) |
| **Git Commit SHA** | `...` |
