// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

/// @dev M1 smoke test: proves the pinned toolchain compiles and the two
/// approved OpenZeppelin components resolve. Removed/replaced from M2 onward.
contract Probe is AccessControl, Pausable {
    constructor(address admin) {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
    }
}

contract ToolchainTest is Test {
    function test_PinnedDependenciesResolve() public {
        Probe p = new Probe(address(this));
        assertTrue(p.hasRole(p.DEFAULT_ADMIN_ROLE(), address(this)));
        assertFalse(p.paused());
    }
}
