# AgriTrace V1

A small, commodity-agnostic agricultural provenance ledger (Solidity 0.8.28, Foundry). It is an independent follow-on to the earlier Honey Chain research and does not reuse its code. Honey is the first intended use; saffron, tea and lavender use the same core with commodity rules kept off-core.

**Status:** V1 implemented and tested by its own author-written suite. It has had NO independent security review or audit, no static analysis, no gas benchmarking and no field validation (Phase 6 not started). Do not use it with real value or for compliance claims.

## Layout
```
src/core/IdentityRegistry.sol    participants, credentials, roles, governance
src/core/ProvenanceCore.sol      batches, lifecycle, custody, evidence, complaints, disputes, pause
src/libraries/Roles.sol          role ids
src/interfaces/                  types, events, errors
test/                            unit, negative, fuzz and integration tests
script/Deploy.s.sol              deployment (registry first, then core)
script/setup.sh                  reproducible toolchain setup
baseline/Honey_Tracker.sol       read-only original hackathon baseline (SHA-256 in DECISION_LOG.md)
docs/ARCHITECTURE.md             implemented architecture, roles, state table, invariants
DEPENDENCIES.md  DECISION_LOG.md  CHANGELOG.md  PROJECT_STATUS.md  TEST_STATUS.md
```

## Build and test
```
git clone --recurse-submodules <repo> && cd agritrace
./script/setup.sh            # pins submodules, installs solc 0.8.28 (Linux x86_64), checks its sha256, builds, tests
forge build && forge test
```
Pinned: solc 0.8.28, Foundry 1.9.0, OpenZeppelin v5.2.0 (`acd4ff7`), forge-std v1.17.0 (see DEPENDENCIES.md).

## Deploy
```
GOVERNANCE=<multisig address> [ADMIN_DELAY=86400] \
forge script script/Deploy.s.sol --rpc-url $RPC --broadcast --private-key $KEY
```
Order: IdentityRegistry(adminDelay, governance), then ProvenanceCore(registry). The script warns if `GOVERNANCE` is an EOA. If Foundry reports a stale broadcast lock, add `--start-fresh`. The script was run against a local anvil chain only; it has not been run on any public network.

## Usage (after governance onboarding)
1. Governance: `registerParticipant(account, credentialDigest, uri, validUntil)` then `grantRole(role, account)`. Register at least TWO auditors (hold lifting requires a different auditor).
2. Producer: `registerBatch(commodityId, massMg, nextNonce, originDigest, originURI)`. Quantities are integer milligrams.
3. Lab: `submitLabResult(batchId, sampleId, passed, reportDigest, reportURI)`.
4. Custody: `proposeCustodyTransfer` (custodian) then `acceptCustodyTransfer` (recipient).
5. Packager: `packageBatch(batchId, sealDigest)`. Print the `batchId` as the QR code.
6. Consumers/anyone: `verifyBatch(batchId)`, `fileComplaint(...)`.
7. Auditors: `suspendBatch`, `reinstateBatch`, `authorizeRetest`, `rejectFailedBatch`, `openDispute`, `resolveDispute`, `dismissComplaint`.

## Known limitations (see docs/ARCHITECTURE.md section 7 and 8)
No signature verification of lab reports; no proof a sample came from its batch; no override if a custodian loses its key; a deployment needs two auditors; complaints can be spammed at the filer's gas cost; governance can be compromised (delay and events make this visible, not impossible); on-chain status cannot stop a physical sale.
## Sepolia Testnet Deployment

AgriTrace V1 is deployed and verified on the Ethereum Sepolia testnet via GitHub Actions (`AgriTrace V1 Deploy (Sepolia)` run `#7`).

| Component / Parameter | Value |
| --- | --- |
| **Network** | Ethereum Sepolia (`Chain ID: 11155111`) |
| **Deployment Date** | 2026-11-27 |
| **Commit** | [`8ef08d1`](https://github.com/aneekmath-droid/agritrace-v1/commit/8ef08d165ca50d2a0f4aa727e919639b115e069d) (`master`) |
| **Toolchain** | Foundry `v1.9.0` |
| **IdentityRegistry** | [`0x993EeB4a2bB5971f679352a55F807F9C99692138`](https://sepolia.etherscan.io/address/0x993EeB4a2bB5971f679352a55F807F9C99692138) |
| **ProvenanceCore** | [`0xeE5343f7Cb1CfceC526DB5166E6b4ABFfDFB247B`](https://sepolia.etherscan.io/address/0xeE5343f7Cb1CfceC526DB5166E6b4ABFfDFB247B) |
| **Governance (Admin)** | [`0xF681b96F671C2D6c2D454e48E1496EaDeA29ddB3`](https://sepolia.etherscan.io/address/0xF681b96F671C2D6c2D454e48E1496EaDeA29ddB3) |
| **Deployer** | [`0x5247eba5FEc828a1bC9C4Cc5A8235612E4A8867d`](https://sepolia.etherscan.io/address/0x5247eba5FEc828a1bC9C4Cc5A8235612E4A8867d) |
| **Admin Transfer Delay** | `86400` seconds (24 hours) |
| **Post-Deploy Check (`PostDeployCheck.s.sol`)** | Passed (`F-01 Separation: PASSED`) |

> **Testnet Note:** Governance on Sepolia currently uses an EOA for testnet iteration; production deployments should use a multisig (e.g., Safe) as `GOVERNANCE`.
