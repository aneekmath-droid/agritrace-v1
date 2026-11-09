// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title IIdentityRegistry
/// @notice Read interface used by ProvenanceCore, plus the registry's events and errors.
/// @dev A wallet address is only an on-chain identity. The registry records a digest of an
///      off-chain credential (licence, accreditation, membership) that governance verified
///      out-of-band. The contract cannot verify that the credential is genuine.
interface IIdentityRegistry {
    /// @notice On-chain record of a verified participant.
    /// @param registered   True once governance has registered the account.
    /// @param suspended    True while governance has suspended the participant.
    /// @param validUntil   Unix time after which the credential is considered expired.
    /// @param credentialDigest keccak256 digest of the off-chain credential document.
    struct Participant {
        bool registered;
        bool suspended;
        uint64 validUntil;
        bytes32 credentialDigest;
    }

    event ParticipantRegistered(address indexed account, bytes32 credentialDigest, string credentialURI, uint64 validUntil);
    event CredentialRenewed(address indexed account, bytes32 credentialDigest, string credentialURI, uint64 validUntil);
    event ParticipantSuspended(address indexed account, bytes32 reasonDigest);
    event ParticipantReinstated(address indexed account);

    error ZeroAddress();
    error InvalidAdminDelay(uint48 provided, uint48 minimum);
    error AdminCannotBeParticipant(address account);
    error AlreadyRegistered(address account);
    error NotRegistered(address account);
    error InvalidDigest();
    error InvalidURILength(uint256 length);
    error InvalidValidity(uint64 validUntil);
    error AlreadySuspended(address account);
    error NotSuspended(address account);
    error UnsupportedRole(bytes32 role);

    /// @notice True if registered, not suspended and credential not expired.
    function isActiveParticipant(address account) external view returns (bool);

    /// @notice True if `account` holds `role` AND is an active participant.
    function isActive(address account, bytes32 role) external view returns (bool);

    /// @notice True if `account` is the current governance (default admin).
    function isAdmin(address account) external view returns (bool);

    /// @notice Returns the stored participant record.
    function getParticipant(address account) external view returns (Participant memory);
}
