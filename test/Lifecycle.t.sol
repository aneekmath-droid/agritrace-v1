// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./utils/Base.sol";
import {IProvenanceCore} from "../src/interfaces/IProvenanceCore.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

contract LifecycleTest is Base {
    IProvenanceCore.Status constant HARVESTED = IProvenanceCore.Status.Harvested;
    IProvenanceCore.Status constant LABTESTED = IProvenanceCore.Status.LabTested;
    IProvenanceCore.Status constant LABFAILED = IProvenanceCore.Status.LabFailed;
    IProvenanceCore.Status constant PACKAGED = IProvenanceCore.Status.Packaged;

    // ----------------------------------------------------------- happy paths
    function test_FullPath_RegisterTestTransferPackage() public {
        bytes32 id = _newBatch();
        _labPass(id);
        assertEq(uint8(_status(id)), uint8(LABTESTED));
        _transfer(id, producer, packager);
        vm.expectEmit(true, true, false, true, address(core));
        emit IProvenanceCore.BatchPackaged(id, packager, keccak256("seal"));
        _package(id);

        (bool exists, IProvenanceCore.Status st, address cust, bool ok) = core.verifyBatch(id);
        assertTrue(exists);
        assertEq(uint8(st), uint8(PACKAGED));
        assertEq(cust, packager);
        assertTrue(ok);
    }

    function test_LabPass_RecordsEvidenceAndEvents() public {
        bytes32 id = _newBatch();
        bytes32 sample = keccak256("S1");
        bytes32 digest = keccak256("R1");
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.EvidenceRecorded(id, 0, IProvenanceCore.EvidenceKind.LabReport, lab, digest, sample, "ipfs://r1");
        vm.expectEmit(true, true, false, true, address(core));
        emit IProvenanceCore.LabResultSubmitted(id, lab, sample, true);
        vm.expectEmit(true, true, true, true, address(core));
        emit IProvenanceCore.StatusChanged(id, HARVESTED, LABTESTED, lab);
        vm.prank(lab);
        core.submitLabResult(id, sample, true, digest, "ipfs://r1");

        assertEq(core.evidenceCount(id), 1);
        IProvenanceCore.EvidenceRecord memory r = core.getEvidence(id, 0);
        assertEq(r.digest, digest);
        assertEq(r.sampleId, sample);
        assertEq(r.issuer, lab);
        assertEq(r.uri, "ipfs://r1");
        assertEq(uint8(r.kind), uint8(IProvenanceCore.EvidenceKind.LabReport));
        assertEq(core.sampleBatch(sample), id);
    }

    function test_LabFail_MovesToLabFailedAndCannotPackage() public {
        bytes32 id = _newBatch();
        _labFail(id);
        assertEq(uint8(_status(id)), uint8(LABFAILED));
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, LABFAILED));
        core.packageBatch(id, keccak256("seal"));
        (,,, bool ok) = core.verifyBatch(id);
        assertFalse(ok);
    }

    // ------------------------------------------------ lab authorization
    function test_LabResult_UnauthorizedCallers() public {
        bytes32 id = _newBatch();
        address[6] memory callers = [producer, packager, auditor, mallory, consumer, gov];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], LAB_ROLE));
            core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");
        }
        assertEq(uint8(_status(id)), uint8(HARVESTED));
    }

    function test_LabResult_RevokedLabCannotCertify() public {
        bytes32 id = _newBatch();
        vm.prank(gov);
        reg.revokeRole(LAB_ROLE, lab);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, lab, LAB_ROLE));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");
        _lab(lab2, id, true); // another accredited lab still can
        assertEq(uint8(_status(id)), uint8(LABTESTED));
    }

    function test_LabResult_SuspendedAndExpiredLabCannotCertify() public {
        bytes32 id = _newBatch();
        vm.prank(gov);
        reg.suspendParticipant(lab, keccak256("n"));
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, lab, LAB_ROLE));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");

        vm.warp(validUntil);
        vm.prank(lab2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, lab2, LAB_ROLE));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");
    }

    function test_LabResult_RevocationTakesEffectBetweenCalls() public {
        bytes32 a = _newBatch();
        bytes32 b = _newBatch();
        _lab(lab, a, true);
        vm.prank(gov);
        reg.revokeRole(LAB_ROLE, lab);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, lab, LAB_ROLE));
        core.submitLabResult(b, keccak256("s"), true, keccak256("d"), "ipfs://x");
    }

    // --------------------------------------------- lab validation / evidence
    function test_LabResult_UnknownBatch() public {
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.BatchNotFound.selector, bytes32(uint256(9))));
        core.submitLabResult(bytes32(uint256(9)), keccak256("s"), true, keccak256("d"), "ipfs://x");
    }

    function test_LabResult_RepeatedCertificationReverts() public {
        bytes32 id = _newBatch();
        _labPass(id);
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, LABTESTED));
        core.submitLabResult(id, keccak256("s2"), true, keccak256("d2"), "ipfs://x");
        assertEq(core.evidenceCount(id), 1); // original evidence untouched
    }

    function test_LabResult_CannotOverwriteFailureWithPass() public {
        bytes32 id = _newBatch();
        _labFail(id);
        vm.prank(lab2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, LABFAILED));
        core.submitLabResult(id, keccak256("s2"), true, keccak256("d2"), "ipfs://x"); // lab shopping blocked
        assertEq(uint8(_status(id)), uint8(LABFAILED));
    }

    function test_LabResult_ZeroSampleDigestAndURIBounds() public {
        bytes32 id = _newBatch();
        vm.startPrank(lab);
        vm.expectRevert(IProvenanceCore.InvalidSample.selector);
        core.submitLabResult(id, bytes32(0), true, keccak256("d"), "ipfs://x");
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.submitLabResult(id, keccak256("s"), true, bytes32(0), "ipfs://x");
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 0));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "");
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidURILength.selector, 257));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), string(new bytes(257)));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), string(new bytes(256)));
        vm.stopPrank();
        assertEq(uint8(_status(id)), uint8(LABTESTED));
    }

    function test_LabResult_SampleCannotBeReusedAcrossBatches() public {
        bytes32 a = _newBatch();
        bytes32 b = _newBatch();
        vm.prank(lab);
        core.submitLabResult(a, keccak256("S"), true, keccak256("D1"), "ipfs://x");
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.SampleAlreadyUsed.selector, keccak256("S")));
        core.submitLabResult(b, keccak256("S"), true, keccak256("D2"), "ipfs://x");
    }

    function test_LabResult_ReportDigestCannotBeReplayedAcrossBatches() public {
        bytes32 a = _newBatch();
        bytes32 b = _newBatch();
        vm.prank(lab);
        core.submitLabResult(a, keccak256("S1"), true, keccak256("D"), "ipfs://x");
        vm.prank(lab2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.EvidenceAlreadyUsed.selector, keccak256("D")));
        core.submitLabResult(b, keccak256("S2"), true, keccak256("D"), "ipfs://x");
        assertEq(uint8(_status(b)), uint8(HARVESTED));
    }

    function test_Evidence_IsAppendOnlyAndImmutable() public {
        bytes32 id = _newBatch();
        _labPass(id);
        IProvenanceCore.EvidenceRecord memory before_ = core.getEvidence(id, 0);
        // no function exists to edit or delete; later activity on the batch leaves record 0 untouched
        _transfer(id, producer, packager);
        _package(id);
        IProvenanceCore.EvidenceRecord memory after_ = core.getEvidence(id, 0);
        assertEq(before_.digest, after_.digest);
        assertEq(before_.uri, after_.uri);
        assertEq(before_.issuer, after_.issuer);
        vm.expectRevert(); // out-of-range index
        core.getEvidence(id, 1);
    }

    function test_Evidence_ZeroInitializedBeforeFirstRecord() public {
        bytes32 id = _newBatch();
        assertEq(core.evidenceCount(id), 0);
        vm.expectRevert(); // empty array has no index 0
        core.getEvidence(id, 0);
    }

    // ------------------------------------------------------ packaging rules
    function test_Package_FromHarvestedReverts() public {
        bytes32 id = _newBatch();
        _transfer(id, producer, packager);
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, HARVESTED));
        core.packageBatch(id, keccak256("seal"));
    }

    function test_Package_TwiceReverts() public {
        bytes32 id = _packagedBatch();
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, PACKAGED));
        core.packageBatch(id, keccak256("seal2"));
    }

    function test_Package_UnauthorizedCallers() public {
        bytes32 id = _newBatch();
        _labPass(id);
        _transfer(id, producer, packager);
        address[6] memory callers = [producer, lab, auditor, mallory, consumer, gov];
        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, callers[i], PACKAGER_ROLE));
            core.packageBatch(id, keccak256("seal"));
        }
    }

    function test_Package_PackagerThatIsNotCustodianReverts() public {
        bytes32 id = _newBatch();
        _labPass(id); // custody still with producer
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotCustodian.selector, id, packager));
        core.packageBatch(id, keccak256("seal"));
        _transfer(id, producer, packager);
        vm.prank(packager2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotCustodian.selector, id, packager2));
        core.packageBatch(id, keccak256("seal"));
    }

    function test_Package_ZeroSealDigestReverts() public {
        bytes32 id = _newBatch();
        _labPass(id);
        _transfer(id, producer, packager);
        vm.prank(packager);
        vm.expectRevert(IProvenanceCore.InvalidDigest.selector);
        core.packageBatch(id, bytes32(0));
    }

    function test_Package_SuspendedPackagerReverts() public {
        bytes32 id = _newBatch();
        _labPass(id);
        _transfer(id, producer, packager);
        vm.prank(gov);
        reg.suspendParticipant(packager, keccak256("n"));
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, packager, PACKAGER_ROLE));
        core.packageBatch(id, keccak256("seal"));
    }

    function test_Package_UnknownBatchReverts() public {
        vm.prank(packager);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.BatchNotFound.selector, bytes32(uint256(5))));
        core.packageBatch(bytes32(uint256(5)), keccak256("seal"));
    }

    function test_LabResult_AfterPackagedReverts() public {
        bytes32 id = _packagedBatch();
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.InvalidStatus.selector, id, PACKAGED));
        core.submitLabResult(id, keccak256("s9"), false, keccak256("d9"), "ipfs://x");
    }

    function test_Package_ClearsPendingTransfer() public {
        bytes32 id = _newBatch();
        _labPass(id);
        _transfer(id, producer, packager);
        vm.prank(packager);
        core.proposeCustodyTransfer(id, packager2);
        assertEq(core.getBatch(id).pendingCustodian, packager2);
        _package(id);
        assertEq(core.getBatch(id).pendingCustodian, address(0));
        vm.prank(packager2);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NoPendingTransfer.selector, id));
        core.acceptCustodyTransfer(id);
    }

    // ----------------------------------------------------------- pause
    function test_Pause_BlocksLabAndPackaging() public {
        bytes32 id = _newBatch();
        vm.prank(gov);
        core.pause();
        vm.prank(lab);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");
        vm.prank(packager);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        core.packageBatch(id, keccak256("seal"));
        vm.prank(gov);
        core.unpause();
        _labPass(id);
        assertEq(uint8(_status(id)), uint8(LABTESTED));
    }

    // ---------------------------------------------------------- fuzzing
    function testFuzz_OnlyActiveLabCanSubmit(address caller) public {
        vm.assume(caller != lab && caller != lab2);
        bytes32 id = _newBatch();
        vm.prank(caller);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.NotActiveRole.selector, caller, LAB_ROLE));
        core.submitLabResult(id, keccak256("s"), true, keccak256("d"), "ipfs://x");
    }

    function testFuzz_LabResultSetsStatusFromVerdict(bool passed) public {
        bytes32 id = _newBatch();
        _lab(lab, id, passed);
        assertEq(uint8(_status(id)), passed ? uint8(LABTESTED) : uint8(LABFAILED));
    }

    function testFuzz_SamplesAndDigestsAreSingleUse(bytes32 sample, bytes32 digest) public {
        vm.assume(sample != bytes32(0) && digest != bytes32(0));
        bytes32 a = _newBatch();
        bytes32 b = _newBatch();
        // derive the "other" values from the inputs so they can never collide with the fuzzed ones
        bytes32 otherDigest = keccak256(abi.encode(digest, "d"));
        bytes32 otherSample = keccak256(abi.encode(sample, "s"));
        vm.prank(lab);
        core.submitLabResult(a, sample, true, digest, "ipfs://x");
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.SampleAlreadyUsed.selector, sample));
        core.submitLabResult(b, sample, true, otherDigest, "ipfs://x");
        vm.prank(lab);
        vm.expectRevert(abi.encodeWithSelector(IProvenanceCore.EvidenceAlreadyUsed.selector, digest));
        core.submitLabResult(b, otherSample, true, digest, "ipfs://x");
    }
}
