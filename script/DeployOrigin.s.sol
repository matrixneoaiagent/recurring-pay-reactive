// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { MockUSD } from "../contracts/MockUSD.sol";
import { SubscriptionHub } from "../contracts/SubscriptionHub.sol";
import { ScriptBase } from "./ScriptBase.sol";

/**
 * @notice Deploys the origin pair on Base Sepolia (chain 84532).
 *
 *   forge script script/DeployOrigin.s.sol:DeployOrigin \
 *     --rpc-url $BASE_RPC --chain-id 84532 --account "$ACCOUNT" --broadcast
 *
 * The hub owner is the broadcaster (`msg.sender` under `startBroadcast`).
 */
contract DeployOrigin is ScriptBase {
    function run() external returns (address mockUsd, address hub) {
        vm.startBroadcast();
        MockUSD token = new MockUSD();
        SubscriptionHub subscriptionHub = new SubscriptionHub(msg.sender);
        vm.stopBroadcast();

        return (address(token), address(subscriptionHub));
    }
}
