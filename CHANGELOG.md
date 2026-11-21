# Changelog
## [Unreleased]
- Added `script/PostDeployCheck.s.sol` post-deployment verification script.
- Added `docs/DEPLOYMENT.md` Phase 7 deployment runbook.
- Added CI Anvil deployment dry-run and post-deploy verification in `.github/workflows/ci.yml`.

## [v1.0.0-phase6] - 2026-11-21
- Enforced admin/participant role separation in `IdentityRegistry` (F-01 remediation, commit `c3b25c9`) with regression tests in `IdentityRegistry.t.sol`, `Lifecycle.t.sol`, and `ProvenanceRegistration.t.sol`.
- Added stateful invariant suite (`test/invariant/AgriTraceInvariant.t.sol`), reproducible CI security workflow (`.github/workflows/security.yml`), and `phase6-gas-snapshot.txt`.
- Completed `docs/SECURITY_REVIEW.md` with triage of all 12 post-fix Slither detector records (0 confirmed vulnerabilities), 189 unit / 190 fuzz+invariant tests passing, and an 84.9% mutation score (run `44808800183`, merged via PR #2 `d98bf3d`).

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
