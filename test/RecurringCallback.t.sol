// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";
import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";

import { RecurringCallback } from "../contracts/RecurringCallback.sol";
import { SubscriptionHub } from "../contracts/SubscriptionHub.sol";
import { MockUSD } from "../contracts/MockUSD.sol";
import { TestBase } from "./utils/TestBase.sol";

contract RecurringCallbackTest is TestBase {
    event CallbackExecuted(
        uint256 indexed planId,
        address indexed subscriber,
        address indexed merchant,
        uint256 amount,
        address token,
        uint256 nonce,
        address reactiveContract
    );

    SubscriptionHub internal hub;
    MockUSD internal usd;
    RecurringCallback internal callback;

    address internal constant PROXY = address(0xB00B1E5);
    address internal constant RC = address(0x5EED);
    address internal constant SUBSCRIBER = address(0xA11CE);
    address internal constant MERCHANT = address(0xB0B);

    uint256 internal constant AMOUNT = 25e6;
    uint64 internal constant PERIOD = 60;
    uint256 internal planId;

    function setUp() public {
        hub = new SubscriptionHub(address(this));
        usd = new MockUSD();
        callback = new RecurringCallback(IPayable(payable(PROXY)), RC, address(hub));
        hub.setCallback(address(callback));

        usd.mint(SUBSCRIBER, 1_000e6);
        vm.prank(SUBSCRIBER);
        usd.approve(address(hub), type(uint256).max);

        vm.prank(SUBSCRIBER);
        planId = hub.createPlan(address(usd), MERCHANT, AMOUNT, PERIOD);

        vm.prank(SUBSCRIBER);
        hub.payNow(planId);
    }

    function testExecuteRecurringPullsAndRecordsReceipt() public {
        vm.expectEmit(true, true, true, true, address(callback));
        emit CallbackExecuted(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1, RC);

        vm.prank(PROXY);
        callback.executeRecurring(RC, planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);

        assertEq(usd.balanceOf(MERCHANT), AMOUNT);
        assertEq(callback.lastNonce(planId), 1);
    }

    function testOnlyServiceProvider() public {
        vm.prank(address(0xBAD));
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, address(0xBAD), PROXY));
        callback.executeRecurring(RC, planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);
    }

    function testOnlyRegisteredReactiveContract() public {
        address wrongRc = address(0xDEAD);

        vm.prank(PROXY);
        vm.expectRevert(abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, wrongRc, RC));
        callback.executeRecurring(wrongRc, planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);
    }

    function testDuplicateCallbackCannotDoublePay() public {
        vm.prank(PROXY);
        callback.executeRecurring(RC, planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);

        vm.prank(PROXY);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NonceNotExecutable.selector, planId, 1));
        callback.executeRecurring(RC, planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);
    }
}
