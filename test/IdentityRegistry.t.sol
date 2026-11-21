// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {IAccessControlDefaultAdminRules} from "@openzeppelin/contracts/access/extensions/IAccessControlDefaultAdminRules.sol";
import {IdentityRegistry} from "../src/core/IdentityRegistry.sol";
import {IIdentityRegistry} from "../src/interfaces/IIdentityRegistry.sol";

contract IdentityRegistryTest is Test {
    IdentityRegistry reg;
    address gov = makeAddr("governance");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address mallory = makeAddr("mallory");
    bytes32 constant DIGEST = keccak256("credential-doc");
    string constant URI = "ipfs://bafycredential";
    uint48 constant DELAY = 1 days;
    uint64 validUntil;

    bytes32 PRODUCER;
    bytes32 LAB;
    bytes32 PACKAGER;
    bytes32 AUDITOR;
    bytes32 ADMIN;

    function setUp() public {
        vm.warp(1_800_000_000);
        reg = new IdentityRegistry(DELAY, gov);
        PRODUCER = reg.PRODUCER_ROLE();
        LAB = reg.LAB_ROLE();
        PACKAGER = reg.PACKAGER_ROLE();
        AUDITOR = reg.AUDITOR_ROLE();
        ADMIN = reg.DEFAULT_ADMIN_ROLE();
        validUntil = uint64(block.timestamp + 365 days);
    }

    function _register(address who) internal {
        vm.prank(gov);
        reg.registerParticipant(who, DIGEST, URI, validUntil);
    }

    function _registerWithRole(address who, bytes32 role) internal {
        _register(who);
        vm.prank(gov);
        reg.grantRole(role, who);
    }

    // ------------------------------------------------------------- constructor
    function test_Constructor_SetsGovernance() public view {
        assertEq(reg.defaultAdmin(), gov);
        assertTrue(reg.isAdmin(gov));
        assertEq(reg.defaultAdminDelay(), DELAY);
    }

    function test_Constructor_RejectsZeroAdmin() public {
        vm.expectRevert(abi.encodeWithSelector(IAccessControlDefaultAdminRules.AccessControlInvalidDefaultAdmin.selector, address(0)));
        new IdentityRegistry(DELAY, address(0));
    }

    function test_Constructor_RejectsShortDelay() public {
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidAdminDelay.selector, uint48(1 hours), uint48(1 days)));
        new IdentityRegistry(1 hours, gov);
    }

    function test_Constructor_NoOperationalRolesGranted() public view {
        assertFalse(reg.hasRole(PRODUCER, gov));
        assertFalse(reg.hasRole(AUDITOR, gov));
    }

    // ------------------------------------------------------------ registration
    function test_Register_Success() public {
        vm.expectEmit(true, false, false, true, address(reg));
        emit IIdentityRegistry.ParticipantRegistered(alice, DIGEST, URI, validUntil);
        _register(alice);
        IIdentityRegistry.Participant memory p = reg.getParticipant(alice);
        assertTrue(p.registered);
        assertFalse(p.suspended);
        assertEq(p.validUntil, validUntil);
        assertEq(p.credentialDigest, DIGEST);
        assertTrue(reg.isActiveParticipant(alice));
    }

    function test_Register_GrantsNoRole() public {
        _register(alice);
        assertFalse(reg.hasRole(PRODUCER, alice));
        assertFalse(reg.isActive(alice, PRODUCER));
    }

    function test_Register_OnlyGovernance() public {
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, mallory, ADMIN));
        reg.registerParticipant(alice, DIGEST, URI, validUntil);
    }

    function test_Register_RevertsZeroAddress() public {
        vm.prank(gov);
        vm.expectRevert(IIdentityRegistry.ZeroAddress.selector);
        reg.registerParticipant(address(0), DIGEST, URI, validUntil);
    }

    function test_Register_RevertsGovernanceAsParticipant() public {
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.AdminCannotBeParticipant.selector, gov));
        reg.registerParticipant(gov, DIGEST, URI, validUntil);
    }

    function test_Register_RevertsDuplicate() public {
        _register(alice);
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.AlreadyRegistered.selector, alice));
        reg.registerParticipant(alice, DIGEST, URI, validUntil);
    }

    function test_Register_RevertsZeroDigest() public {
        vm.prank(gov);
        vm.expectRevert(IIdentityRegistry.InvalidDigest.selector);
        reg.registerParticipant(alice, bytes32(0), URI, validUntil);
    }

    function test_Register_RevertsEmptyURI() public {
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidURILength.selector, 0));
        reg.registerParticipant(alice, DIGEST, "", validUntil);
    }

    function test_Register_URIBoundary256Ok_257Reverts() public {
        vm.startPrank(gov);
        reg.registerParticipant(alice, DIGEST, string(new bytes(256)), validUntil);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidURILength.selector, 257));
        reg.registerParticipant(bob, DIGEST, string(new bytes(257)), validUntil);
        vm.stopPrank();
    }

    function test_Register_RevertsExpiredOrPresentValidity() public {
        vm.startPrank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidValidity.selector, uint64(block.timestamp)));
        reg.registerParticipant(alice, DIGEST, URI, uint64(block.timestamp));
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidValidity.selector, uint64(1)));
        reg.registerParticipant(alice, DIGEST, URI, 1);
        vm.stopPrank();
    }

    // ------------------------------------------------------------------- roles
    function test_GrantRole_RequiresRegistration() public {
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.NotRegistered.selector, alice));
        reg.grantRole(PRODUCER, alice);
    }

    function test_GrantRole_AllFourOperationalRoles() public {
        _register(alice);
        vm.startPrank(gov);
        reg.grantRole(PRODUCER, alice);
        reg.grantRole(LAB, alice);
        reg.grantRole(PACKAGER, alice);
        reg.grantRole(AUDITOR, alice);
        vm.stopPrank();
        assertTrue(reg.isActive(alice, PRODUCER));
        assertTrue(reg.isActive(alice, LAB));
        assertTrue(reg.isActive(alice, PACKAGER));
        assertTrue(reg.isActive(alice, AUDITOR));
    }

    function test_GrantRole_RejectsUnknownRole() public {
        _register(alice);
        bytes32 bogus = keccak256("BOGUS");
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.UnsupportedRole.selector, bogus));
        reg.grantRole(bogus, alice);
    }

    function test_GrantRole_AdminRoleCannotBeGrantedDirectly() public {
        _register(alice);
        vm.prank(gov);
        vm.expectRevert(IAccessControlDefaultAdminRules.AccessControlEnforcedDefaultAdminRules.selector);
        reg.grantRole(ADMIN, alice);
    }

    function test_GrantRole_OnlyGovernance() public {
        _register(alice);
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, mallory, ADMIN));
        reg.grantRole(PRODUCER, alice);
    }

    function test_PrivilegeEscalation_ParticipantCannotGrantRoles() public {
        _registerWithRole(alice, PRODUCER);
        _register(bob);
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, alice, ADMIN));
        reg.grantRole(AUDITOR, alice);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, alice, ADMIN));
        reg.grantRole(PRODUCER, bob);
        vm.expectRevert(IAccessControlDefaultAdminRules.AccessControlEnforcedDefaultAdminRules.selector);
        reg.grantRole(ADMIN, alice);
        vm.stopPrank();
        assertFalse(reg.hasRole(AUDITOR, alice));
    }

    function test_RevokeRole_Governance() public {
        _registerWithRole(alice, LAB);
        assertTrue(reg.isActive(alice, LAB));
        vm.prank(gov);
        reg.revokeRole(LAB, alice);
        assertFalse(reg.isActive(alice, LAB));
        assertTrue(reg.isActiveParticipant(alice)); // still a registered participant
    }

    function test_RevokeRole_Unauthorized() public {
        _registerWithRole(alice, LAB);
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, mallory, ADMIN));
        reg.revokeRole(LAB, alice);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, bob, ADMIN));
        reg.revokeRole(LAB, alice);
        assertTrue(reg.isActive(alice, LAB));
    }

    function test_RenounceRole_ParticipantMayRemoveOwnRole() public {
        _registerWithRole(alice, PRODUCER);
        vm.prank(alice);
        reg.renounceRole(PRODUCER, alice);
        assertFalse(reg.isActive(alice, PRODUCER));
    }

    function test_RenounceRole_CannotRenounceForOthers() public {
        _registerWithRole(alice, PRODUCER);
        vm.prank(mallory);
        vm.expectRevert(IAccessControl.AccessControlBadConfirmation.selector);
        reg.renounceRole(PRODUCER, alice);
    }

    function test_RenounceRole_AdminCannotRenounceInstantly() public {
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IAccessControlDefaultAdminRules.AccessControlEnforcedDefaultAdminDelay.selector, uint48(0)));
        reg.renounceRole(ADMIN, gov);
        assertTrue(reg.isAdmin(gov));
    }

    // -------------------------------------------------------------- suspension
    function test_Suspend_DeactivatesAllRoles() public {
        _registerWithRole(alice, PRODUCER);
        vm.startPrank(gov);
        reg.grantRole(LAB, alice);
        reg.suspendParticipant(alice, keccak256("notice"));
        vm.stopPrank();
        assertFalse(reg.isActive(alice, PRODUCER));
        assertFalse(reg.isActive(alice, LAB));
        assertTrue(reg.hasRole(PRODUCER, alice)); // role retained but inactive
        assertTrue(reg.getParticipant(alice).suspended);
    }

    function test_Suspend_Reinstate_RestoresActivity() public {
        _registerWithRole(alice, PRODUCER);
        vm.startPrank(gov);
        reg.suspendParticipant(alice, keccak256("notice"));
        reg.reinstateParticipant(alice);
        vm.stopPrank();
        assertTrue(reg.isActive(alice, PRODUCER));
    }

    function test_Suspend_Guards() public {
        vm.startPrank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.NotRegistered.selector, alice));
        reg.suspendParticipant(alice, keccak256("x"));
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.NotRegistered.selector, alice));
        reg.reinstateParticipant(alice);
        reg.registerParticipant(alice, DIGEST, URI, validUntil);
        vm.expectRevert(IIdentityRegistry.InvalidDigest.selector);
        reg.suspendParticipant(alice, bytes32(0));
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.NotSuspended.selector, alice));
        reg.reinstateParticipant(alice);
        reg.suspendParticipant(alice, keccak256("x"));
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.AlreadySuspended.selector, alice));
        reg.suspendParticipant(alice, keccak256("x"));
        vm.stopPrank();
    }

    function test_Suspend_OnlyGovernance() public {
        _register(alice);
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, mallory, ADMIN));
        reg.suspendParticipant(alice, keccak256("x"));
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, alice, ADMIN));
        reg.reinstateParticipant(alice);
    }

    // ----------------------------------------------------------------- expiry
    function test_Expiry_DeactivatesAtValidUntil() public {
        _registerWithRole(alice, PRODUCER);
        vm.warp(validUntil - 1);
        assertTrue(reg.isActive(alice, PRODUCER));
        vm.warp(validUntil);
        assertFalse(reg.isActive(alice, PRODUCER));
    }

    function test_Renew_RestoresExpiredParticipant() public {
        _registerWithRole(alice, PRODUCER);
        vm.warp(validUntil + 1);
        assertFalse(reg.isActive(alice, PRODUCER));
        bytes32 newDigest = keccak256("renewed");
        uint64 newUntil = uint64(block.timestamp + 100 days);
        vm.prank(gov);
        reg.renewCredential(alice, newDigest, "ipfs://renewed", newUntil);
        assertTrue(reg.isActive(alice, PRODUCER));
        assertEq(reg.getParticipant(alice).credentialDigest, newDigest);
    }

    function test_Renew_DoesNotLiftSuspension() public {
        _registerWithRole(alice, PRODUCER);
        vm.startPrank(gov);
        reg.suspendParticipant(alice, keccak256("x"));
        reg.renewCredential(alice, DIGEST, URI, uint64(block.timestamp + 10 days));
        vm.stopPrank();
        assertFalse(reg.isActive(alice, PRODUCER));
    }

    function test_Renew_Guards() public {
        vm.startPrank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.NotRegistered.selector, alice));
        reg.renewCredential(alice, DIGEST, URI, validUntil);
        reg.registerParticipant(alice, DIGEST, URI, validUntil);
        vm.expectRevert(IIdentityRegistry.InvalidDigest.selector);
        reg.renewCredential(alice, bytes32(0), URI, validUntil);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidURILength.selector, 0));
        reg.renewCredential(alice, DIGEST, "", validUntil);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidValidity.selector, uint64(block.timestamp)));
        reg.renewCredential(alice, DIGEST, URI, uint64(block.timestamp));
        vm.stopPrank();
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, mallory, ADMIN));
        reg.renewCredential(alice, DIGEST, URI, validUntil);
    }

    // ------------------------------------------------------ governance rotation
    /// @dev Enforces F-01 invariant: an already-registered participant cannot be nominated as governance.
    function test_AdminTransfer_RejectsRegisteredParticipant() public {
        _registerWithRole(bob, PRODUCER);

        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.AdminCannotBeParticipant.selector, bob));
        reg.beginDefaultAdminTransfer(bob);
    }

    /// @dev Enforces F-01 invariant: a pending admin cannot be registered until the transfer is cancelled.
    function test_AdminTransfer_PendingAdminCannotBeRegisteredUntilCancelled() public {
        vm.prank(gov);
        reg.beginDefaultAdminTransfer(bob);

        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.AdminCannotBeParticipant.selector, bob));
        reg.registerParticipant(bob, DIGEST, URI, validUntil);

        vm.prank(gov);
        reg.cancelDefaultAdminTransfer();

        vm.prank(gov);
        reg.registerParticipant(bob, DIGEST, URI, validUntil);
        assertTrue(reg.isActiveParticipant(bob));
    }

    function test_AdminTransfer_TwoStepWithDelay() public {
        vm.prank(gov);
        reg.beginDefaultAdminTransfer(bob);
        // new admin cannot accept before the delay elapses
        (, uint48 schedule) = reg.pendingDefaultAdmin();
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IAccessControlDefaultAdminRules.AccessControlEnforcedDefaultAdminDelay.selector, schedule));
        reg.acceptDefaultAdminTransfer();
        assertEq(reg.defaultAdmin(), gov);

        vm.warp(block.timestamp + DELAY + 1);
        // only the proposed admin can accept
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(IAccessControlDefaultAdminRules.AccessControlInvalidDefaultAdmin.selector, mallory));
        reg.acceptDefaultAdminTransfer();
        vm.prank(bob);
        reg.acceptDefaultAdminTransfer();

        assertEq(reg.defaultAdmin(), bob);
        assertFalse(reg.isAdmin(gov));
        // old governance has lost all power
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, gov, ADMIN));
        reg.registerParticipant(alice, DIGEST, URI, validUntil);
    }

    function test_AdminTransfer_CancelBeforeAccept() public {
        vm.prank(gov);
        reg.beginDefaultAdminTransfer(bob);
        vm.prank(gov);
        reg.cancelDefaultAdminTransfer();
        vm.warp(block.timestamp + DELAY + 1);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IAccessControlDefaultAdminRules.AccessControlInvalidDefaultAdmin.selector, bob));
        reg.acceptDefaultAdminTransfer();
        assertEq(reg.defaultAdmin(), gov);
    }

    function test_AdminTransfer_OnlyGovernanceCanBegin() public {
        vm.prank(mallory);
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, mallory, ADMIN));
        reg.beginDefaultAdminTransfer(mallory);
    }

    // ----------------------------------------------------------------- fuzzing
    function testFuzz_NonGovernanceCanNeverRegisterOrGrant(address caller, address target) public {
        vm.assume(caller != gov && caller != address(0));
        vm.assume(target != address(0) && target != gov);
        vm.startPrank(caller);
        vm.expectRevert();
        reg.registerParticipant(target, DIGEST, URI, validUntil);
        vm.expectRevert();
        reg.grantRole(PRODUCER, target);
        vm.expectRevert();
        reg.suspendParticipant(target, DIGEST);
        vm.stopPrank();
        assertFalse(reg.getParticipant(target).registered);
    }

    function testFuzz_CredentialValidity(uint64 until, uint16 uriLen) public {
        uint256 len = bound(uriLen, 0, 400);
        string memory uri = string(new bytes(len));
        vm.prank(gov);
        if (len == 0 || len > 256) {
            vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidURILength.selector, len));
        } else if (until <= block.timestamp) {
            vm.expectRevert(abi.encodeWithSelector(IIdentityRegistry.InvalidValidity.selector, until));
        }
        reg.registerParticipant(alice, DIGEST, uri, until);
    }
}
