# Test Status

- Milestone: Phase 6 (v1.0.0-phase6, commit d98bf3d)
- Generated: 2026-11-21T12:19:00Z via GitHub Actions run 44808800183 (attempt 2, PR #2 merge commit e056fa14faf00006070507cd29436115ea1c5ad8)
- forge: forge Version: 1.9.0 | solc 0.8.28 | evm cancun | optimizer 200 runs | fuzz runs 256
- Exit code of forge test: 0

## Per-suite results
```
Ran 10 tests for test/Integration.t.sol:IntegrationTest
Suite result: ok. 10 passed; 0 failed; 0 skipped; finished in 7.76ms (5.58ms CPU time)
Ran 30 tests for test/Custody.t.sol:CustodyTest
Suite result: ok. 30 passed; 0 failed; 0 skipped; finished in 114.00ms (108.75ms CPU time)
Ran 28 tests for test/Lifecycle.t.sol:LifecycleTest
Suite result: ok. 28 passed; 0 failed; 0 skipped; finished in 132.66ms (130.54ms CPU time)
Ran 35 tests for test/ProvenanceRegistration.t.sol:ProvenanceRegistrationTest
Suite result: ok. 35 passed; 0 failed; 0 skipped; finished in 69.30ms (66.99ms CPU time)
Ran 40 tests for test/IdentityRegistry.t.sol:IdentityRegistryTest
Suite result: ok. 40 passed; 0 failed; 0 skipped; finished in 38.18ms (37.27ms CPU time)
Ran 46 tests for test/Disputes.t.sol:DisputesTest
Suite result: ok. 46 passed; 0 failed; 0 skipped; finished in 156.87ms (174.76ms CPU time)
Ran 6 test suites in 272.73ms (518.77ms CPU time): 189 tests passed, 0 failed, 0 skipped (189 total tests)
```

## Failing or skipped tests
```
none
```

Note: The extended fuzz/invariant campaign in `.github/workflows/security.yml` passed 190/190 tests across 7 suites (including `AgriTraceInvariant.t.sol`).
