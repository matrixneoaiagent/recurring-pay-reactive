// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { MockUSD } from "../contracts/MockUSD.sol";
import { RecurringReactive } from "../contracts/RecurringReactive.sol";
import { SubscriptionHub } from "../contracts/SubscriptionHub.sol";
import { MockSystem } from "./utils/MockSystem.sol";
import { TestBase } from "./utils/TestBase.sol";
import { Vm } from "./utils/Vm.sol";

/**
 * @notice End-to-end (single-EVM) check: the exact `Due` log emitted by the hub
 *         is converted into the `LogRecord` the Omni system would deliver, and
 *         the RC must produce the expected callback payload from it.
 */
contract IntegrationTest is TestBase {
    address internal constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 internal constant ORIGIN_CHAIN = 84532;
    uint256 internal constant TOPIC0 = 0xfaf6db12f22d80fc8f2a70661b768f83d279bd1df0a6250b67ae75341b0d9d55;

    address internal constant SUBSCRIBER = address(0xA11CE);
    address internal constant MERCHANT = address(0xB0B);
    address internal constant CALLBACK = address(0xCA11BAC4);
    uint256 internal constant AMOUNT = 25e6;

    SubscriptionHub internal hub;
    MockUSD internal usd;
    RecurringReactive internal rc;
    uint256 internal planId;

    function setUp() public {
        MockSystem impl = new MockSystem();
        vm.etch(SYSTEM_ADDR, address(impl).code);

        usd = new MockUSD();
        hub = new SubscriptionHub(address(this));
        rc = new RecurringReactive(ORIGIN_CHAIN, address(hub), TOPIC0, ORIGIN_CHAIN);
        rc.setCallback(CALLBACK);

        usd.mint(SUBSCRIBER, 1_000e6);
        vm.prank(SUBSCRIBER);
        usd.approve(address(hub), type(uint256).max);

        vm.prank(SUBSCRIBER);
        planId = hub.createPlan(address(usd), MERCHANT, AMOUNT, 60);
    }

    function testDueLogDrivesReactivePayload() public {
        vm.recordLogs();
        vm.prank(SUBSCRIBER);
        hub.payNow(planId);

        Vm.Log[] memory logs = vm.getRecordedLogs();
        Vm.Log memory dueLog;
        bool found;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(hub) && logs[i].topics.length == 4 && logs[i].topics[0] == bytes32(TOPIC0)) {
                dueLog = logs[i];
                found = true;
                break;
            }
        }
        assertTrue(found);

        // Reproduce the record the Reactive Network hands to react().
        IReactive.LogRecord memory record = IReactive.LogRecord({
            chainId: ORIGIN_CHAIN,
            contractAddress: address(hub),
            topic0: uint256(dueLog.topics[0]),
            topic1: uint256(dueLog.topics[1]),
            topic2: uint256(dueLog.topics[2]),
            topic3: uint256(dueLog.topics[3]),
            data: dueLog.data,
            blockNumber: block.number,
            opCode: 1,
            blockHash: uint256(keccak256("block")),
            txHash: uint256(keccak256("origin-tx")),
            logIndex: 0
        });

        vm.prank(SYSTEM_ADDR);
        rc.react(record);

        MockSystem system = MockSystem(SYSTEM_ADDR);
        assertEq(system.callbackCount(), 1);
        assertEq(system.lastDestChainId(), ORIGIN_CHAIN);
        assertEq(system.lastRecipient(), CALLBACK);
        assertTrue(rc.processedNonce(planId, 1));

        (
            address rcArg,
            uint256 planIdArg,
            address subscriberArg,
            address merchantArg,
            uint256 amountArg,
            address tokenArg,
            uint256 nonceArg
        ) = _payloadArgs(system.lastPayload());

        assertEq(rcArg, address(0));
        assertEq(planIdArg, planId);
        assertEq(subscriberArg, SUBSCRIBER);
        assertEq(merchantArg, MERCHANT);
        assertEq(amountArg, AMOUNT);
        assertEq(tokenArg, address(usd));
        assertEq(nonceArg, 1);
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
}
