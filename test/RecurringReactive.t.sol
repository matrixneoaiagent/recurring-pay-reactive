// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { RecurringReactive } from "../contracts/RecurringReactive.sol";
import { MockSystem } from "./utils/MockSystem.sol";
import { TestBase } from "./utils/TestBase.sol";

contract RecurringReactiveTest is TestBase {
    event ReactionRequested(
        uint256 indexed planId,
        uint256 indexed nonce,
        bytes32 indexed originTxHash,
        uint256 destinationChainId,
        address callback,
        bytes32 payloadHash
    );

    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 internal constant ORIGIN_CHAIN = 84532;
    uint256 internal constant DEST_CHAIN = 84532;
    address internal constant ORIGIN_CONTRACT = address(0x0B0B);
    address internal constant CALLBACK = address(0xCA11BAC4);

    // keccak256("Due(uint256,address,address,uint256,address,uint256)")
    uint256 internal constant TOPIC0 = 0xfaf6db12f22d80fc8f2a70661b768f83d279bd1df0a6250b67ae75341b0d9d55;

    address internal constant SUBSCRIBER = address(0xA11CE);
    address internal constant MERCHANT = address(0xB0B);
    address internal constant TOKEN = address(0x70CE);
    uint256 internal constant AMOUNT = 25e6;

    RecurringReactive internal rc;

    function setUp() public {
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);

        rc = new RecurringReactive(ORIGIN_CHAIN, ORIGIN_CONTRACT, TOPIC0, DEST_CHAIN);
        rc.setCallback(CALLBACK);
    }

    function _log(uint256 planId, uint256 nonce) internal view returns (IReactive.LogRecord memory log_) {
        log_ = IReactive.LogRecord({
            chainId: ORIGIN_CHAIN,
            contractAddress: ORIGIN_CONTRACT,
            topic0: TOPIC0,
            topic1: planId,
            topic2: uint256(uint160(SUBSCRIBER)),
            topic3: uint256(uint160(MERCHANT)),
            data: abi.encode(AMOUNT, TOKEN, nonce),
            blockNumber: 1,
            opCode: 1,
            blockHash: uint256(keccak256("block")),
            txHash: uint256(keccak256(abi.encode(planId, nonce))),
            logIndex: 0
        });
    }

    function _react(IReactive.LogRecord memory log_) internal {
        vm.prank(SYSTEM_ADDR);
        rc.react(log_);
    }

    function _payloadArgs(bytes memory payload)
        internal
        pure
        returns (
            address rc_,
            uint256 planId_,
            address subscriber_,
            address merchant_,
            uint256 amount_,
            address token_,
            uint256 nonce_
        )
    {
        require(payload.length == 4 + 7 * 32, "unexpected payload length");
        bytes memory body = new bytes(payload.length - 4);
        for (uint256 i = 0; i < body.length; i++) {
            body[i] = payload[i + 4];
        }
        return abi.decode(body, (address, uint256, address, address, uint256, address, uint256));
    }

    function testConstructorSubscribesToDue() public view {
        MockSystem system = MockSystem(SYSTEM_ADDR);
        assertEq(system.subscribeCount(), 1);
        assertEq(system.lastChainId(), ORIGIN_CHAIN);
        assertEq(system.lastContract(), ORIGIN_CONTRACT);
        assertEq(system.lastTopic0(), TOPIC0);
        assertEq(rc.owner(), address(this));
        assertEq(rc.callback(), CALLBACK);
    }

    function testReactRequestsCallback() public {
        bytes memory expectedPayload = abi.encodeWithSignature(
            "executeRecurring(address,uint256,address,address,uint256,address,uint256)",
            address(0),
            7,
            SUBSCRIBER,
            MERCHANT,
            AMOUNT,
            TOKEN,
            3
        );
        bytes32 expectedTxHash = bytes32(keccak256(abi.encode(uint256(7), uint256(3))));

        vm.expectEmit(true, true, true, true, address(rc));
        emit ReactionRequested(7, 3, expectedTxHash, DEST_CHAIN, CALLBACK, keccak256(expectedPayload));

        _react(_log(7, 3));

        MockSystem system = MockSystem(SYSTEM_ADDR);
        assertEq(system.callbackCount(), 1);
        assertEq(system.lastDestChainId(), DEST_CHAIN);
        assertEq(system.lastRecipient(), CALLBACK);
        assertEq(uint256(system.lastGasLimit()), 500_000);

        (
            address rcArg,
            uint256 planIdArg,
            address subscriberArg,
            address merchantArg,
            uint256 amountArg,
            address tokenArg,
            uint256 nonceArg
        ) = _payloadArgs(system.lastPayload());

        assertEq(rcArg, address(0)); // placeholder; the system injects the RC address
        assertEq(planIdArg, 7);
        assertEq(subscriberArg, SUBSCRIBER);
        assertEq(merchantArg, MERCHANT);
        assertEq(amountArg, AMOUNT);
        assertEq(tokenArg, TOKEN);
        assertEq(nonceArg, 3);
        assertEq(rc.lastReactionAt(7), block.timestamp);
    }

    function testReactOnlySystem() public {
        vm.prank(address(0xBAD));
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, address(0xBAD), SYSTEM_ADDR));
        rc.react(_log(1, 1));
    }

    function testReactIgnoresMismatchedLogs() public {
        IReactive.LogRecord memory log_ = _log(1, 1);

        log_.chainId = 1;
        _react(log_);

        log_ = _log(1, 1);
        log_.contractAddress = address(0xDEAD);
        _react(log_);

        log_ = _log(1, 1);
        log_.topic0 = 0x1234;
        _react(log_);

        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 0);
    }

    function testReactIgnoresInvalidPayload() public {
        IReactive.LogRecord memory log_ = _log(1, 1);
        log_.data = abi.encode(AMOUNT, address(0), uint256(1)); // zero token
        _react(log_);

        log_ = _log(1, 1);
        log_.data = abi.encode(uint256(0), TOKEN, uint256(1)); // zero amount
        _react(log_);

        log_ = _log(1, 1);
        log_.data = abi.encode(AMOUNT, TOKEN, uint256(0)); // zero nonce
        _react(log_);

        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 0);
    }

    function testPerPlanCooldown() public {
        vm.warp(1_000);

        _react(_log(1, 1));
        _react(_log(1, 1)); // duplicate delivery at the same timestamp
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 1);

        vm.warp(1_009); // still inside the 10 s cooldown
        _react(_log(1, 1));
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 1);

        vm.warp(1_010);
        _react(_log(1, 2));
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 2);

        // Another plan is independent.
        _react(_log(2, 1));
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 3);
    }

    function testDuplicateNonceIgnoredAfterCooldown() public {
        vm.warp(1_000);
        _react(_log(1, 1));
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 1);

        vm.warp(2_000); // cooldown long expired, but the nonce is already processed
        _react(_log(1, 1));
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 1);

        _react(_log(1, 2));
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 2);
    }

    function testPauseAndResume() public {
        rc.pause();
        assertTrue(rc.paused());
        assertEq(MockSystem(SYSTEM_ADDR).unsubscribeCount(), 1);

        _react(_log(1, 1));
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 0);

        rc.resume{ value: 0.1 ether }();
        assertFalse(rc.paused());
        assertEq(MockSystem(SYSTEM_ADDR).subscribeCount(), 2);

        _react(_log(1, 1));
        assertEq(MockSystem(SYSTEM_ADDR).callbackCount(), 1);
    }

    function testOwnerSetters() public {
        rc.setReactionCooldown(0);
        assertEq(uint256(rc.reactionCooldown()), 0);

        vm.prank(address(0xBAD));
        vm.expectRevert(abi.encodeWithSelector(RecurringReactive.NotOwner.selector, address(0xBAD)));
        rc.setCallback(address(0xDEAD));

        vm.expectRevert(abi.encodeWithSelector(RecurringReactive.InvalidCooldown.selector, 2 days));
        rc.setReactionCooldown(2 days);

        vm.expectRevert(RecurringReactive.ZeroAddress.selector);
        rc.setCallback(address(0));
    }
}
