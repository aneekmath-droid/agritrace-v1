// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {IdentityRegistry} from "../src/core/IdentityRegistry.sol";
import {ProvenanceCore} from "../src/core/ProvenanceCore.sol";
import {Roles} from "../src/libraries/Roles.sol";

/// @title PostDeployCheck
/// @notice Read-only post-deployment verification script for AgriTrace V1 deployments.
/// @dev Environment variables:
///        REGISTRY            (required) address of deployed IdentityRegistry
///        CORE                (required) address of deployed ProvenanceCore
///        EXPECTED_GOVERNANCE (required) address expected to hold DEFAULT_ADMIN_ROLE
///        EXPECTED_MIN_DELAY  (optional) minimum delay in seconds, default 1 days (86400)
contract PostDeployCheck is Script {
    function run() external view {
        address registryAddr = vm.envAddress("REGISTRY");
        address coreAddr = vm.envAddress("CORE");
        address expectedGovernance = vm.envAddress("EXPECTED_GOVERNANCE");
        uint48 expectedMinDelay = uint48(vm.envOr("EXPECTED_MIN_DELAY", uint256(1 days)));

        check(registryAddr, coreAddr, expectedGovernance, expectedMinDelay);
    }

    /// @notice Verification logic, callable directly or by run().
    function check(
        address registryAddr,
        address coreAddr,
        address expectedGovernance,
        uint48 expectedMinDelay
    ) public view {
        require(registryAddr != address(0), "REGISTRY address cannot be zero");
        require(coreAddr != address(0), "CORE address cannot be zero");
        require(expectedGovernance != address(0), "EXPECTED_GOVERNANCE address cannot be zero");

        require(registryAddr.code.length > 0, "REGISTRY has no bytecode");
        require(coreAddr.code.length > 0, "CORE has no bytecode");

        IdentityRegistry registry = IdentityRegistry(registryAddr);
        ProvenanceCore core = ProvenanceCore(coreAddr);

        require(registry.defaultAdmin() == expectedGovernance, "governance mismatch");
        require(registry.defaultAdminDelay() >= expectedMinDelay, "admin delay below expected minimum");
        require(address(core.registry()) == address(registry), "core registry link mismatch");
        require(!core.paused(), "core is paused");

        // F-01 separation check
        require(!registry.hasRole(Roles.PRODUCER_ROLE, expectedGovernance), "governance holds PRODUCER_ROLE");
        require(!registry.hasRole(Roles.LAB_ROLE, expectedGovernance), "governance holds LAB_ROLE");
        require(!registry.hasRole(Roles.PACKAGER_ROLE, expectedGovernance), "governance holds PACKAGER_ROLE");
        require(!registry.hasRole(Roles.AUDITOR_ROLE, expectedGovernance), "governance holds AUDITOR_ROLE");
        require(!registry.getParticipant(expectedGovernance).registered, "governance is registered as participant");

        if (expectedGovernance.code.length == 0) {
            console2.log("WARNING: EXPECTED_GOVERNANCE is an EOA, not a contract/multisig. Acceptable for local tests only.");
        }

        console2.log("chainid            :", block.chainid);
        console2.log("IdentityRegistry   :", registryAddr);
        console2.log("ProvenanceCore     :", coreAddr);
        console2.log("governance (admin) :", registry.defaultAdmin());
        console2.log("admin delay (s)    :", registry.defaultAdminDelay());
        console2.log("core paused        :", core.paused());
        console2.log("F-01 separation    : OK");
    }
}
