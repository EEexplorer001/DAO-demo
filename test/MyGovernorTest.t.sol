// SPDX-License-Identifier: MIT
pragma solidity ^0.8.18;

import {Test, console} from "forge-std/Test.sol";
import {MyGovernor} from "../src/MyGovernor.sol";
import {GovToken} from "../src/GovToken.sol";
import {TimeLock} from "../src/TimeLock.sol";
import {Box} from "../src/Box.sol";

contract MyGovernorTest is Test {
    MyGovernor governor;
    GovToken govToken;
    TimeLock timelock;
    Box box;

    address public USER = makeAddr("user");
    uint256 public constant INITIAL_SUPPLY = 100 ether;

    uint256 public constant MIN_DELAY = 1 hours; // after the vote passes
    uint256 public constant VOTING_DELAY = 1; // how many blocks till a vote is active
    uint256 public constant VOTING_PERIOD = 50400; // how many blocks to vote

    address[] proposers;
    address[] executors;
    uint256[] values;
    bytes[] calldatas;
    address[] targets;

    function setUp() public {
        govToken = new GovToken();
        govToken.mint(USER, INITIAL_SUPPLY);

        vm.startPrank(USER);
        govToken.delegate(USER); // delegate voting power to self
        timelock = new TimeLock(MIN_DELAY, proposers, executors, address(this));
        box = new Box(address(timelock));
        governor = new MyGovernor(govToken, timelock);
        vm.stopPrank();

        bytes32 proposerRole = timelock.PROPOSER_ROLE();
        bytes32 executorRole = timelock.EXECUTOR_ROLE();

        // Use timelock contract itself to grant roles
        vm.prank(address(timelock));
        timelock.grantRole(proposerRole, address(governor));
        vm.prank(address(timelock));
        timelock.grantRole(executorRole, address(0));
        // revoking admin role from test contract (if needed)
        bytes32 defaultAdmin = timelock.DEFAULT_ADMIN_ROLE();
        timelock.revokeRole(defaultAdmin, address(this));
    }

    function testCantUpdateBoxWithoutGovernance() public {
        vm.expectRevert();
        box.store(42);
    }

    function testGovernanceUpdatesBox() public {
        uint256 valueToStore = 888;
        string memory description = "Store 888 in the Box";
        bytes memory encodedFunctionCall = abi.encodeWithSignature("store(uint256)", valueToStore);
        values.push(0);
        calldatas.push(encodedFunctionCall);
        targets.push(address(box));

        // 1. Propose to the dao
        uint256 proposalId = governor.propose(targets, values, calldatas, description);

        // View the state
        console.log("Proposal State after proposing:", uint256(governor.state(proposalId))); // should be 0 = Pending
        vm.warp(block.timestamp + VOTING_DELAY + 1); // skip forward to start voting
        vm.roll(block.number + VOTING_DELAY + 1);

        console.log("Proposal State after voting delay:", uint256(governor.state(proposalId))); // should be 1 = Active

        // 2. Vote
        string memory reason = "I like this proposal";
        uint8 voteWay = 1; // 0 = Against, 1 = For, 2 = Abstain

        vm.prank(USER);
        governor.castVoteWithReason(proposalId, voteWay, reason);
        vm.warp(block.timestamp + VOTING_PERIOD + 1); // skip forward to end voting
        vm.roll(block.number + VOTING_PERIOD + 1);

        // 3. Queue the Tx
        bytes32 descriptionHash = keccak256(abi.encodePacked(description));
        governor.queue(targets, values, calldatas, descriptionHash);
        vm.warp(block.timestamp + MIN_DELAY + 1); // skip forward past timelock
        vm.roll(block.number + MIN_DELAY + 1);

        // 4. Execute
        governor.execute(targets, values, calldatas, descriptionHash);

        assert(box.getNumber() == valueToStore);
        console.log("Box number:", box.getNumber());
    }
}
