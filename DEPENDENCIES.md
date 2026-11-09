# AgriTrace V1 - Pinned Dependency Manifest

| Component | Version | Pin | Source |
|---|---|---|---|
| Solidity compiler | 0.8.28 (`0.8.28+commit.7893614a`) | binary sha256 `9a0fb7e0db2c0641dbae1c5cc645dc686820c83af516226abb1c0a2f76636f25` | https://github.com/ethereum/solidity/releases/tag/v0.8.28 (`solc-static-linux`) |
| Foundry (forge) | 1.9.0 (commit `6056c5845d34205a83cf7108042adb137325c9df`) | release tarball `foundry_v1.9.0_linux_amd64.tar.gz`; `forge` sha256 `26fc0c5ef0574f543acf496674160fe9a2175922ae44fd32f46ee2d09fdff4bc` | https://github.com/foundry-rs/foundry/releases/tag/v1.9.0 |
| OpenZeppelin Contracts | v5.2.0 | git commit `acd4ff74de833399287ed6b31b4debf6b2b35527` | https://github.com/OpenZeppelin/openzeppelin-contracts (submodule `lib/openzeppelin-contracts`) |
| forge-std (test only) | v1.17.0 | git commit `f3dae6e6ee381f25eb6a246f7da9b85c91a68219` | https://github.com/foundry-rs/forge-std (submodule `lib/forge-std`) |

EVM target: `cancun`. Optimizer: on, 200 runs. `bytecode_hash = "none"`.

## OpenZeppelin components used in V1
- `AccessControlDefaultAdminRules` (an AccessControl extension; IdentityRegistry roles and delayed two-step governance transfer) and `Pausable` (ProvenanceCore emergency stop).
- NOT used: `Ownable`, `ReentrancyGuard`, `ECDSA` (no V1 need).

## Verification status
- Tag-to-commit mappings above were read from the upstream repositories with `git ls-remote` / `git describe` on 2026-11-09.
- Newer upstream releases exist (solc up to v0.8.38, OpenZeppelin up to v5.7.0 at time of check). V1 keeps the versions approved in the Phase 4 spec. Bumping is a separate, logged decision.
- The sandbox could not reach binaries.soliditylang.org, so solc was taken from the official GitHub release asset. Its sha256 is recorded here but was not compared against an independently published checksum.
