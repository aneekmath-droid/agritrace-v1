// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {IdentityRegistry} from "../src/core/IdentityRegistry.sol";
import {ProvenanceCore} from "../src/core/ProvenanceCore.sol";

/// @title Deploy
/// @notice Deploys AgriTrace V1 in the required order: (1) IdentityRegistry, (2) ProvenanceCore.
/// @dev Environment variables:
///        GOVERNANCE   (required) address that becomes DEFAULT_ADMIN_ROLE; intended to be a multisig (e.g. a Safe).
///        ADMIN_DELAY  (optional) seconds for admin transfers, >= 86400; default 86400.
///      Example:
///        GOVERNANCE=0x... forge script script/Deploy.s.sol --rpc-url $RPC --broadcast --private-key $KEY
///      The script cannot verify that GOVERNANCE is a multisig; it only warns if it is an EOA.
contract Deploy is Script {
    function run() external returns (IdentityRegistry registry, ProvenanceCore core) {
        address governance = vm.envAddress("GOVERNANCE");
        uint48 delay = uint48(vm.envOr("ADMIN_DELAY", uint256(1 days)));

        if (governance.code.length == 0) {
            console2.log("WARNING: GOVERNANCE is an EOA, not a contract/multisig. Acceptable for local tests only.");
        }

        vm.startBroadcast();
        (registry, core) = deploy(governance, delay);
        vm.stopBroadcast();

        console2.log("chainid            :", block.chainid);
        console2.log("IdentityRegistry   :", address(registry));
        console2.log("ProvenanceCore     :", address(core));
        console2.log("governance (admin) :", registry.defaultAdmin());
        console2.log("admin delay (s)    :", registry.defaultAdminDelay());
    }

    /// @notice Deployment logic, separated from broadcasting so tests can call it directly.
    function deploy(address governance, uint48 delay) public returns (IdentityRegistry registry, ProvenanceCore core) {
        registry = new IdentityRegistry(delay, governance); // 1. registry (reverts on zero governance / short delay)
        core = new ProvenanceCore(registry); // 2. core, bound to the registry immutably

        // post-deployment sanity checks
        require(registry.defaultAdmin() == governance, "governance mismatch");
        require(address(core.registry()) == address(registry), "registry link mismatch");
        require(!core.paused(), "core paused at deploy");
    }
}
