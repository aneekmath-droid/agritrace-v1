// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./utils/Base.sol";
import {ProvenanceCore} from "../src/core/ProvenanceCore.sol";
import {IProvenanceCore} from "../src/interfaces/IProvenanceCore.sol";
import {IIdentityRegistry} from "../src/interfaces/IIdentityRegistry.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

contract ProvenanceRegistrationTest is Base {
    // ------------------------------------------------------------- constructor
    function test_Constructor_StoresRegistry() public view {
        assertEq(address(core.registry()), address(reg));
        assertFalse(core.paused());
    }

    function test_Constructor_RejectsZeroAndEOARegistry() public {
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidRegistry.selector, address(0)));
        new ProvenanceCore(IIdentityRegistry(address(0)));
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidRegistry.selector, mallory));
        new ProvenanceCore(IIdentityRegistry(mallory));
    }

    // ------------------------------------------------------------- happy path
    function test_Register_StoresBatchAndEmits() public {
        bytes32 expectedId = core.computeBatchId(producer, 0);
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.BatchRegistered(expectedId, producer, HONEY, MASS, 0, ORIGIN, URI);
        vm.prank(producer);
        bytes32 id = core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);

        assertEq(id, expectedId);
        IProvenanceCore.Batch memory b = core.getBatch(id);
        assertEq(b.commodityId, HONEY);
        assertEq(b.originDigest, ORIGIN);
        assertEq(b.massMg, MASS);
        assertEq(b.producer, producer);
        assertEq(b.custodian, producer);
        assertEq(b.createdAt, uint64(block.timestamp));
        assertEq(uint8(b.status), uint8(IProvenanceCore.Status.Harvested));
        assertEq(b.pendingCustodian, address(0));
        assertEq(b.activeComplaintId, 0);
        assertEq(b.holdOpenedBy, address(0));
        assertEq(core.nextNonce(producer), 1);
        assertTrue(core.batchExists(id));
    }

    function test_Register_CoreIsCommodityAgnostic() public {
        vm.prank(producer);
        bytes32 a = core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
        vm.prank(producer);
        bytes32 b = core.registerBatch(SAFFRON, 1_000, 1, ORIGIN, URI); // 1 g of saffron
        assertEq(core.getBatch(a).commodityId, HONEY);
        assertEq(core.getBatch(b).commodityId, SAFFRON);
        assertEq(core.getBatch(b).massMg, 1_000);
    }

    // ---------------------------------------------------------- batch identity
    function test_BatchId_MatchesSpecifiedFormula() public view {
        bytes32 expected = keccak256(abi.encode(block.chainid, address(core), producer, uint64(7)));
        assertEq(core.computeBatchId(producer, 7), expected);
    }

    function test_BatchId_DiffersAcrossChains() public {
        bytes32 idA = core.computeBatchId(producer, 0);
        vm.chainId(999);
        bytes32 idB = core.computeBatchId(producer, 0);
        assertTrue(idA != idB);
    }

    function test_BatchId_DiffersAcrossContractDeployments() public {
        ProvenanceCore other = new ProvenanceCore(reg);
        assertTrue(core.computeBatchId(producer, 0) != other.computeBatchId(producer, 0));
    }

    function test_BatchId_DiffersAcrossProducersAndNonces() public view {
        assertTrue(core.computeBatchId(producer, 0) != core.computeBatchId(producer2, 0));
        assertTrue(core.computeBatchId(producer, 0) != core.computeBatchId(producer, 1));
    }

    function test_BatchId_IsPredictableBeforeRegistration() public {
        bytes32 predicted = core.computeBatchId(producer, core.nextNonce(producer));
        assertEq(_newBatch(), predicted);
    }

    // ------------------------------------------------- duplicates and nonces
    function test_Nonce_SequentialProgression() public {
        bytes32 a = _newBatch();
        bytes32 b = _newBatch();
        bytes32 c = _newBatch();
        assertTrue(a != b && b != c && a != c);
        assertEq(core.nextNonce(producer), 3);
    }

    function test_Nonce_ReplayOfUsedNonceReverts() public {
        _newBatch();
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidNonce.selector, uint64(1), uint64(0)));
        core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
    }

    function test_Nonce_SkippingAheadReverts() public {
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidNonce.selector, uint64(0), uint64(5)));
        core.registerBatch(HONEY, MASS, 5, ORIGIN, URI);
    }

    function test_Nonce_IsPerProducer() public {
        _newBatch(producer);
        _newBatch(producer);
        assertEq(core.nextNonce(producer2), 0);
        bytes32 id = _newBatch(producer2);
        assertEq(core.getBatch(id).producer, producer2);
    }

    function test_FailedRegistrationDoesNotConsumeNonce() public {
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidMass.selector, uint256(0)));
        core.registerBatch(HONEY, 0, 0, ORIGIN, URI);
        assertEq(core.nextNonce(producer), 0);
    }

    // ----------------------------------------------------- authorization
    function test_Register_RevertsForNonProducerRoles() public {
        address[5] memory callers = [lab, packager, auditor, mallory, gov];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], PRODUCER_ROLE));
            core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
        }
    }

    function test_Register_RevertsForSuspendedProducer() public {
        vm.prank(gov);
        reg.suspendParticipant(producer, keccak256("notice"));
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, producer, PRODUCER_ROLE));
        core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
    }

    function test_Register_RevertsForRevokedProducer() public {
        vm.prank(gov);
        reg.revokeRole(PRODUCER_ROLE, producer);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, producer, PRODUCER_ROLE));
        core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
    }

    function test_Register_RevertsForExpiredCredential() public {
        vm.warp(validUntil);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, producer, PRODUCER_ROLE));
        core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
    }

    function test_Register_WorksAgainAfterReinstatement() public {
        vm.startPrank(gov);
        reg.suspendParticipant(producer, keccak256("n"));
        reg.reinstateParticipant(producer);
        vm.stopPrank();
        assertTrue(core.batchExists(_newBatch()));
    }

    // ------------------------------------------------------- input validation
    function test_Register_RevertsZeroCommodity() public {
        vm.prank(producer);
        vm.expectRevert(IProvenanceCore.InvalidCommodity.selector);
        core.registerBatch(bytes32(0), MASS, 0, ORIGIN, URI);
    }

    function test_Register_MassBoundaries() public {
        uint256 max = MAX_MASS;
        vm.startPrank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidMass.selector, uint256(0)));
        core.registerBatch(HONEY, 0, 0, ORIGIN, URI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidMass.selector, max + 1));
        core.registerBatch(HONEY, max + 1, 0, ORIGIN, URI);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidMass.selector, type(uint256).max));
        core.registerBatch(HONEY, type(uint256).max, 0, ORIGIN, URI);
        core.registerBatch(HONEY, 1, 0, ORIGIN, URI);       // 1 mg accepted
        core.registerBatch(HONEY, max, 1, ORIGIN, URI);     // maximum accepted
        vm.stopPrank();
    }

    function test_Register_RevertsZeroOriginDigest() public {
        vm.prank(producer);
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.registerBatch(HONEY, MASS, 0, bytes32(0), URI);
    }

    function test_Register_OriginURIBounds() public {
        vm.startPrank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 0));
        core.registerBatch(HONEY, MASS, 0, ORIGIN, "");
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 257));
        core.registerBatch(HONEY, MASS, 0, ORIGIN, string(new bytes(257)));
        core.registerBatch(HONEY, MASS, 0, ORIGIN, string(new bytes(256)));
        core.registerBatch(HONEY, MASS, 1, ORIGIN, string(new bytes(1)));
        vm.stopPrank();
    }

    // ------------------------------------------------------- pause controls
    function test_Pause_OnlyGovernance() public {
        address[5] memory callers = [producer, lab, packager, auditor, mallory];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotGovernance.selector, callers[i]));
            core.pause();
        }
        assertFalse(core.paused());
    }

    function test_Unpause_OnlyGovernance() public {
        vm.prank(gov);
        core.pause();
        vm.prank(auditor);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotGovernance.selector, auditor));
        core.unpause();
        assertTrue(core.paused());
    }

    function test_Pause_BlocksRegistrationAndUnpauseRestores() public {
        vm.prank(gov);
        core.pause();
        vm.prank(producer);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
        vm.prank(gov);
        core.unpause();
        assertTrue(core.batchExists(_newBatch()));
    }

    function test_Pause_FollowsGovernanceRotation() public {
        address newGov = makeAddr("newGovernance");
        vm.prank(gov);
        reg.beginDefaultAdminTransfer(newGov);
        vm.warp(block.timestamp + 1 days + 1);
        vm.prank(newGov);
        reg.acceptDefaultAdminTransfer();
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotGovernance.selector, gov));
        core.pause();
        vm.prank(newGov);
        core.pause();
        assertTrue(core.paused());
    }

    function test_Pause_DoubleAndUnpauseWhenNotPausedRevert() public {
        vm.startPrank(gov);
        vm.expectRevert(Pausable.ExpectedPause.selector);
        core.unpause();
        core.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.pause();
        vm.stopPrank();
    }

    // ---------------------------------------------------------------- views
    function test_GetBatch_RevertsForUnknownId() public {
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.BatchNotFound.selector, bytes32(uint256(1))));
        core.getBatch(bytes32(uint256(1)));
        assertFalse(core.batchExists(bytes32(uint256(1))));
    }

    function test_VerifyBatch_UnknownAndNew() public {
        (bool exists,, address cust, bool ok) = core.verifyBatch(bytes32(uint256(1)));
        assertFalse(exists);
        assertFalse(ok);
        assertEq(cust, address(0));

        bytes32 id = _newBatch();
        IProvenanceCore.Status st;
        (exists, st, cust, ok) = core.verifyBatch(id);
        assertTrue(exists);
        assertEq(uint8(st), uint8(IProvenanceCore.Status.Harvested));
        assertEq(cust, producer);
        assertFalse(ok); // not packaged => not verified for sale
    }

    // --------------------------------------------------------------- fuzzing
    function testFuzz_MassValidation(uint256 mass) public {
        vm.prank(producer);
        if (mass == 0 || mass > MAX_MASS) {
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidMass.selector, mass));
            core.registerBatch(HONEY, mass, 0, ORIGIN, URI);
            assertEq(core.nextNonce(producer), 0);
        } else {
            bytes32 id = core.registerBatch(HONEY, mass, 0, ORIGIN, URI);
            assertEq(core.getBatch(id).massMg, mass);
        }
    }

    function testFuzz_WrongNonceAlwaysReverts(uint64 nonce) public {
        vm.assume(nonce != 0);
        vm.prank(producer);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidNonce.selector, uint64(0), nonce));
        core.registerBatch(HONEY, MASS, nonce, ORIGIN, URI);
    }

    function testFuzz_BatchIdsAreUniquePerProducerNonce(address p1, address p2, uint64 n1, uint64 n2) public view {
        vm.assume(p1 != p2 || n1 != n2);
        assertTrue(core.computeBatchId(p1, n1) != core.computeBatchId(p2, n2));
    }

    function testFuzz_URILengthValidation(uint16 len) public {
        uint256 l = bound(len, 0, 600);
        vm.prank(producer);
        if (l == 0 || l > 256) {
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, l));
        }
        core.registerBatch(HONEY, MASS, 0, ORIGIN, string(new bytes(l)));
    }

    function testFuzz_UnauthorizedCallersCannotRegister(address caller) public {
        vm.assume(caller != producer && caller != producer2);
        vm.prank(caller);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, caller, PRODUCER_ROLE));
        core.registerBatch(HONEY, MASS, 0, ORIGIN, URI);
    }
}
