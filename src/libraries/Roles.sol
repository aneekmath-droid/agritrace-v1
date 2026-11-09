// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title Roles
/// @notice Role identifiers shared by IdentityRegistry and ProvenanceCore.
/// @dev Identifiers are namespaced keccak256 hashes so they cannot collide with
///      other AccessControl deployments. DEFAULT_ADMIN_ROLE (0x00) is the
///      governance role and is deliberately NOT part of this library.
library Roles {
    /// @notice May register batches (harvest/production events) and hold custody.
    bytes32 internal constant PRODUCER_ROLE = keccak256("AGRITRACE.V1.PRODUCER_ROLE");
    /// @notice May submit laboratory results. Holds no custody and no dispute powers.
    bytes32 internal constant LAB_ROLE = keccak256("AGRITRACE.V1.LAB_ROLE");
    /// @notice May package a laboratory-passed batch it currently holds, and hold custody.
    bytes32 internal constant PACKAGER_ROLE = keccak256("AGRITRACE.V1.PACKAGER_ROLE");
    /// @notice May suspend/reinstate batches and accept/resolve disputes. Cannot
    ///         register batches, submit lab results, move custody or change roles.
    bytes32 internal constant AUDITOR_ROLE = keccak256("AGRITRACE.V1.AUDITOR_ROLE");

    /// @notice True if `role` is one of the four operational V1 roles.
    function isOperational(bytes32 role) internal pure returns (bool) {
        return role == PRODUCER_ROLE || role == LAB_ROLE || role == PACKAGER_ROLE || role == AUDITOR_ROLE;
    }
}
