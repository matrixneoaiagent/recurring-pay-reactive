// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { SubscriptionHub } from "../contracts/SubscriptionHub.sol";
import { MockUSD } from "../contracts/MockUSD.sol";
import { TestBase } from "./utils/TestBase.sol";

contract SubscriptionHubTest is TestBase {
    event Due(
        uint256 indexed planId,
        address indexed subscriber,
        address indexed merchant,
        uint256 amount,
        address token,
        uint256 nonce
    );

    event Paid(
        uint256 indexed planId,
        address indexed subscriber,
        address indexed merchant,
        uint256 amount,
        address token,
        uint256 nonce,
        uint64 paidAt
    );

    SubscriptionHub internal hub;
    MockUSD internal usd;

    address internal constant SUBSCRIBER = address(0xA11CE);
    address internal constant MERCHANT = address(0xB0B);
    address internal constant CALLBACK = address(0xCA11BAC4);
    address internal constant STRANGER = address(0xBAD);

    uint256 internal constant AMOUNT = 25e6; // 25 mUSD
    uint64 internal constant PERIOD = 60;

    uint256 internal planId;

    function setUp() public {
        hub = new SubscriptionHub(address(this));
        usd = new MockUSD();

        usd.mint(SUBSCRIBER, 1_000e6);

        vm.prank(SUBSCRIBER);
        usd.approve(address(hub), type(uint256).max);

        vm.prank(SUBSCRIBER);
        planId = hub.createPlan(address(usd), MERCHANT, AMOUNT, PERIOD);

        hub.setCallback(CALLBACK);
    }

    function testCreatePlanStoresPlan() public view {
        (
            address subscriber,
            address merchant,
            address token,
            uint96 amount,
            uint64 periodSeconds,
            uint64 nextDue,
            uint64 createdAt,
            uint256 dueNonce,
            uint256 lastExecutedNonce,
            bool active
        ) = hub.plans(planId);

        assertEq(subscriber, SUBSCRIBER);
        assertEq(merchant, MERCHANT);
        assertEq(token, address(usd));
        assertEq(uint256(amount), AMOUNT);
        assertEq(uint256(periodSeconds), PERIOD);
        assertEq(uint256(nextDue), uint256(createdAt) + PERIOD);
        assertEq(dueNonce, 0);
        assertEq(lastExecutedNonce, 0);
        assertTrue(active);
        assertEq(hub.planCount(), 1);
    }

    function testCreatePlanRejectsBadInput() public {
        vm.prank(SUBSCRIBER);
        vm.expectRevert(SubscriptionHub.ZeroAddress.selector);
        hub.createPlan(address(0), MERCHANT, AMOUNT, PERIOD);

        vm.prank(SUBSCRIBER);
        vm.expectRevert(SubscriptionHub.ZeroAddress.selector);
        hub.createPlan(address(usd), address(0), AMOUNT, PERIOD);

        vm.prank(SUBSCRIBER);
        vm.expectRevert(SubscriptionHub.InvalidAmount.selector);
        hub.createPlan(address(usd), MERCHANT, 0, PERIOD);

        vm.prank(SUBSCRIBER);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.InvalidPeriod.selector, 29));
        hub.createPlan(address(usd), MERCHANT, AMOUNT, 29);
    }

    function testPayNowEmitsDueAndAdvancesSchedule() public {
        vm.warp(1_000_000);
        uint64 expectedNextDue = uint64(1_000_000) + PERIOD;

        vm.expectEmit(true, true, true, true, address(hub));
        emit Due(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);

        vm.prank(SUBSCRIBER);
        uint256 nonce = hub.payNow(planId);

        assertEq(nonce, 1);
        assertEq(hub.dueNonce(planId), 1);
        (,,,,, uint64 nextDue,,,,) = hub.plans(planId);
        assertEq(uint256(nextDue), uint256(expectedNextDue));
    }

    function testPayNowRejectsStranger() public {
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NotSubscriber.selector, STRANGER));
        hub.payNow(planId);
    }

    function testMerchantCannotPayNowEarly() public {
        vm.prank(MERCHANT);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NotSubscriber.selector, MERCHANT));
        hub.payNow(planId);
    }

    function testMarkDueIsPermissionlessAndPeriodGated() public {
        uint64 firstDue = uint64(block.timestamp) + PERIOD;

        // Before the due time: revert, do not emit.
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.PlanNotDue.selector, planId, firstDue));
        hub.markDue(planId);

        vm.warp(firstDue);

        vm.expectEmit(true, true, true, true, address(hub));
        emit Due(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);

        vm.prank(STRANGER); // anyone can poke; the hub is the trust boundary
        assertEq(hub.markDue(planId), 1);

        // Immediately poking again is a no-op (nextDue moved forward).
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.PlanNotDue.selector, planId, block.timestamp + PERIOD));
        hub.markDue(planId);

        vm.warp(block.timestamp + PERIOD);
        vm.prank(STRANGER);
        assertEq(hub.markDue(planId), 2);
    }

    function testExecutePullTransfersAndPaysOnce() public {
        vm.prank(SUBSCRIBER);
        hub.payNow(planId);

        uint256 merchantBefore = usd.balanceOf(MERCHANT);

        vm.expectEmit(true, true, true, true, address(hub));
        emit Paid(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1, uint64(block.timestamp));

        vm.prank(CALLBACK);
        hub.executePull(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);

        assertEq(usd.balanceOf(MERCHANT), merchantBefore + AMOUNT);
        assertTrue(hub.isExecuted(planId, 1));

        (,,,,,,,, uint256 lastExecutedNonce,) = hub.plans(planId);
        assertEq(lastExecutedNonce, 1);

        // A duplicate delivery of the same nonce must not move funds twice.
        vm.prank(CALLBACK);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NonceNotExecutable.selector, planId, 1));
        hub.executePull(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);
    }

    function testExecutePullOnlyCallback() public {
        vm.prank(SUBSCRIBER);
        hub.payNow(planId);

        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NotCallback.selector, STRANGER));
        hub.executePull(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);
    }

    function testExecutePullRejectsTamperedPayload() public {
        vm.prank(SUBSCRIBER);
        hub.payNow(planId);

        vm.prank(CALLBACK);
        vm.expectRevert(SubscriptionHub.PayloadMismatch.selector);
        hub.executePull(planId, SUBSCRIBER, MERCHANT, AMOUNT + 1, address(usd), 1);
    }

    function testExecutePullRejectsUnknownNonce() public {
        vm.prank(CALLBACK);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NonceNotExecutable.selector, planId, 7));
        hub.executePull(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 7);
    }

    function testCancelPlanBlocksFurtherPulls() public {
        vm.prank(SUBSCRIBER);
        hub.cancelPlan(planId);

        vm.prank(SUBSCRIBER);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.PlanNotActive.selector, planId));
        hub.payNow(planId);

        vm.prank(CALLBACK);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.PlanNotActive.selector, planId));
        hub.executePull(planId, SUBSCRIBER, MERCHANT, AMOUNT, address(usd), 1);
    }

    function testCancelPlanOnlySubscriber() public {
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NotSubscriber.selector, STRANGER));
        hub.cancelPlan(planId);
    }

    function testSetCallbackOnlyOwner() public {
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NotOwner.selector, STRANGER));
        hub.setCallback(STRANGER);
    }

    function testTransferOwnership() public {
        hub.transferOwnership(STRANGER);
        assertEq(hub.owner(), STRANGER);

        vm.prank(address(this));
        vm.expectRevert(abi.encodeWithSelector(SubscriptionHub.NotOwner.selector, address(this)));
        hub.setCallback(STRANGER);
    }
}
