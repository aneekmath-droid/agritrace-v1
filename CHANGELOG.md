# Changelog
## [Unreleased]
### M6 - 2026-11-09
- Added `script/Deploy.s.sol`, `test/Integration.t.sol` (10 tests), `docs/ARCHITECTURE.md`; rewrote `README.md`.
- Deployment verified on a local anvil chain.
### M5 - 2026-11-09
- ProvenanceCore: `fileComplaint`, `dismissComplaint`, `suspendBatch`, `reinstateBatch`, `authorizeRetest`, `rejectFailedBatch`, `openDispute`, `resolveDispute`, `complaintCount`, `getComplaint`.
- Tests: `test/Disputes.t.sol` (46 tests incl. resolution matrix and 3 fuzz tests).
### M4 - 2026-11-09
- ProvenanceCore: `submitLabResult`, `packageBatch`, `proposeCustodyTransfer`, `acceptCustodyTransfer`, `cancelCustodyTransfer`, evidence append helper and read views (`evidenceCount`, `getEvidence`, `sampleBatch`).
- Interface: added error `NotActiveHolder`.
- Tests: `test/Lifecycle.t.sol` (27), `test/Custody.t.sol` (30); fixture helpers in `test/utils/Base.sol`.
### M3 - 2026-11-09
- Added `src/interfaces/IProvenanceCore.sol` (all V1 types, events, errors), `src/core/ProvenanceCore.sol` (registration, deterministic IDs, views, pause/unpause).
- Added `test/utils/Base.sol` and `test/ProvenanceRegistration.t.sol` (35 tests incl. 5 fuzz).
### M2 - 2026-11-09
- Added `src/libraries/Roles.sol`, `src/interfaces/IIdentityRegistry.sol`, `src/core/IdentityRegistry.sol`.
- Added `test/IdentityRegistry.t.sol` (38 tests incl. 2 fuzz tests); removed the temporary `test/Toolchain.t.sol`.
- Added `script/gen_test_status.sh`, `PROJECT_STATUS.md`, `TEST_STATUS.md`.
### M1 - 2026-11-09
- Initialized Foundry project (`foundry.toml`, `remappings.txt`).
- Pinned solc 0.8.28, OpenZeppelin v5.2.0 (commit acd4ff7), forge-std v1.17.0.
- Added `test/Toolchain.t.sol` smoke test (temporary).
- Added baseline copy of `Honey_Tracker.sol` (read-only) with recorded SHA-256.
