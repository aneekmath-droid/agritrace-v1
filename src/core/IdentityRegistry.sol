// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {AccessControlDefaultAdminRules} from
    "@openzeppelin/contracts/access/extensions/AccessControlDefaultAdminRules.sol";
import {IIdentityRegistry} from "../interfaces/IIdentityRegistry.sol";
import {Roles} from "../libraries/Roles.sol";

/// @title IdentityRegistry
/// @author AgriTrace V1
/// @notice Maps wallet addresses to governance-verified participants and operational roles.
/// @dev Built on OpenZeppelin AccessControlDefaultAdminRules (v5.2.0):
///      - exactly one DEFAULT_ADMIN_ROLE holder (governance, intended to be a multisig);
///      - admin transfer is two-step and delayed; admin cannot be renounced instantly.
///      Trust assumptions: governance is trusted to verify credentials off-chain. A multisig
///      is NOT decentralisation; it is a quorum of identifiable signers. A compromised
///      governance can register hostile participants; the transfer delay and public events
///      only make such actions visible, not impossible.
///      Governance can only manage identities; it cannot touch batches in ProvenanceCore
///      (other than pause/unpause).
contract IdentityRegistry is AccessControlDefaultAdminRules, IIdentityRegistry {
    // ---------------------------------------------------------------- constants
    /// @notice Role identifiers (re-exported from Roles for external callers).
    bytes32 public constant PRODUCER_ROLE = Roles.PRODUCER_ROLE;
    bytes32 public constant LAB_ROLE = Roles.LAB_ROLE;
    bytes32 public constant PACKAGER_ROLE = Roles.PACKAGER_ROLE;
    bytes32 public constant AUDITOR_ROLE = Roles.AUDITOR_ROLE;

    /// @notice Minimum delay for default-admin transfers set at deployment.
    uint48 public constant MIN_ADMIN_DELAY = 1 days;
    /// @notice Maximum length in bytes of an off-chain credential reference (emitted, not stored).
    uint256 public constant MAX_URI_BYTES = 256;

    // ------------------------------------------------------------------ storage
    mapping(address account => Participant) private _participants;

    // -------------------------------------------------------------- constructor
    /// @param initialAdminDelay Seconds an admin transfer must wait (>= MIN_ADMIN_DELAY).
    /// @param governance Initial default admin (non-zero; intended multisig address).
    constructor(uint48 initialAdminDelay, address governance)
        AccessControlDefaultAdminRules(_checkDelay(initialAdminDelay), governance)
    {}

    function _checkDelay(uint48 delay) private pure returns (uint48) {
        if (delay < MIN_ADMIN_DELAY) revert InvalidAdminDelay(delay, MIN_ADMIN_DELAY);
        return delay;
    }

    // ------------------------------------------------- participant administration
    /// @notice Registers a verified participant. Does not grant any role.
    /// @param account Wallet of the participant (must not be governance or zero).
    /// @param credentialDigest keccak256 of the off-chain credential document (non-zero).
    /// @param credentialURI Off-chain reference (1..256 bytes); emitted only, not stored.
    /// @param validUntil Credential expiry (must be in the future).
    function registerParticipant(
        address account,
        bytes32 credentialDigest,
        string calldata credentialURI,
        uint64 validUntil
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (account == address(0)) revert ZeroAddress();
        (address pendingAdmin,) = pendingDefaultAdmin();
        if (hasRole(DEFAULT_ADMIN_ROLE, account) || account == pendingAdmin) {
            revert AdminCannotBeParticipant(account);
        }
        if (_participants[account].registered) revert AlreadyRegistered(account);
        _validateCredential(credentialDigest, credentialURI, validUntil);

        _participants[account] = Participant({
            registered: true,
            suspended: false,
            validUntil: validUntil,
            credentialDigest: credentialDigest
        });
        emit ParticipantRegistered(account, credentialDigest, credentialURI, validUntil);
    }

    /// @notice Replaces the credential record (renewal or re-issuance). Suspension is unaffected.
    function renewCredential(
        address account,
        bytes32 credentialDigest,
        string calldata credentialURI,
        uint64 validUntil
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        Participant storage p = _participants[account];
        if (!p.registered) revert NotRegistered(account);
        _validateCredential(credentialDigest, credentialURI, validUntil);
        p.credentialDigest = credentialDigest;
        p.validUntil = validUntil;
        emit CredentialRenewed(account, credentialDigest, credentialURI, validUntil);
    }

    /// @notice Suspends a participant: all of its roles stop being "active" immediately.
    /// @param reasonDigest Digest of the off-chain suspension notice (non-zero).
    function suspendParticipant(address account, bytes32 reasonDigest) external onlyRole(DEFAULT_ADMIN_ROLE) {
        Participant storage p = _participants[account];
        if (!p.registered) revert NotRegistered(account);
        if (p.suspended) revert AlreadySuspended(account);
        if (reasonDigest == bytes32(0)) revert InvalidDigest();
        p.suspended = true;
        emit ParticipantSuspended(account, reasonDigest);
    }

    /// @notice Lifts a suspension.
    function reinstateParticipant(address account) external onlyRole(DEFAULT_ADMIN_ROLE) {
        Participant storage p = _participants[account];
        if (!p.registered) revert NotRegistered(account);
        if (!p.suspended) revert NotSuspended(account);
        p.suspended = false;
        emit ParticipantReinstated(account);
    }

    // ------------------------------------------------------------------- views
    /// @inheritdoc IIdentityRegistry
    function isActiveParticipant(address account) public view returns (bool) {
        Participant storage p = _participants[account];
        return p.registered && !p.suspended && p.validUntil > block.timestamp;
    }

    /// @inheritdoc IIdentityRegistry
    function isActive(address account, bytes32 role) external view returns (bool) {
        return hasRole(role, account) && isActiveParticipant(account);
    }

    /// @inheritdoc IIdentityRegistry
    function isAdmin(address account) external view returns (bool) {
        return hasRole(DEFAULT_ADMIN_ROLE, account);
    }

    /// @inheritdoc IIdentityRegistry
    function getParticipant(address account) external view returns (Participant memory) {
        return _participants[account];
    }

    // ---------------------------------------------------------------- internals
    function _validateCredential(bytes32 digest, string calldata uri, uint64 validUntil) private view {
        if (digest == bytes32(0)) revert InvalidDigest();
        uint256 len = bytes(uri).length;
        if (len == 0 || len > MAX_URI_BYTES) revert InvalidURILength(len);
        if (validUntil <= block.timestamp) revert InvalidValidity(validUntil);
    }

    /// @dev Prevents nominating an already-registered participant as governance (F-01).
    function _beginDefaultAdminTransfer(address newAdmin) internal override {
        if (_participants[newAdmin].registered) revert AdminCannotBeParticipant(newAdmin);
        super._beginDefaultAdminTransfer(newAdmin);
    }

    /// @dev Operational roles can only be granted to registered participants, and only the four
    ///      V1 operational roles exist. Admin transfer keeps OZ semantics. Revocation is unrestricted
    ///      by this override (so governance can always remove a role).
    function _grantRole(bytes32 role, address account) internal override returns (bool) {
        if (role != DEFAULT_ADMIN_ROLE) {
            if (!Roles.isOperational(role)) revert UnsupportedRole(role);
            if (!_participants[account].registered) revert NotRegistered(account);
        }
        return super._grantRole(role, account);
    }
}
