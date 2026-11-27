// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";

import { RecurringCallback } from "../contracts/RecurringCallback.sol";
import { ScriptBase } from "./ScriptBase.sol";

/**
 * @notice Deploys the destination callback on Base Sepolia (chain 84532).
 *
 * Env:
 *   CALLBACK_PROXY  0x476F44b11F5C942c58f4c8E3d0300E5710743585 (Base Sepolia)
 *   RC_ADDRESS      RecurringReactive address on Lasna
 *   HUB_ADDRESS     SubscriptionHub address on Base Sepolia
 *
 *   forge script script/DeployCallback.s.sol:DeployCallback \
 *     --rpc-url $BASE_RPC --chain-id 84532 --account "$ACCOUNT" --broadcast
 */
contract DeployCallback is ScriptBase {
    function run() external returns (address callback) {
        address callbackProxy = vm.envAddress("CALLBACK_PROXY");
        address reactiveContract = vm.envAddress("RC_ADDRESS");
        address hub = vm.envAddress("HUB_ADDRESS");

        vm.startBroadcast();
        RecurringCallback receiver = new RecurringCallback(IPayable(payable(callbackProxy)), reactiveContract, hub);
        vm.stopBroadcast();

        return address(receiver);
    }
}
