// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { RecurringReactive } from "../contracts/RecurringReactive.sol";
import { ScriptBase } from "./ScriptBase.sol";

/**
 * @notice Deploys the Reactive contract on Lasna (chain 5318007).
 *
 * Env:
 *   ORIGIN_CHAIN_ID  84532
 *   ORIGIN_CONTRACT  SubscriptionHub address on Base Sepolia
 *   TOPIC0           0xfaf6db12f22d80fc8f2a70661b768f83d279bd1df0a6250b67ae75341b0d9d55
 *   DEST_CHAIN_ID    84532
 *   RC_FUND          native lREACT attached at deploy (default 0.5 ether)
 *
 *   forge script script/DeployReactive.s.sol:DeployReactive \
 *     --rpc-url $LASNA_RPC --chain-id 5318007 --account "$ACCOUNT" --broadcast
 */
contract DeployReactive is ScriptBase {
    function run() external returns (address reactive) {
        uint256 originChainId = vm.envUint("ORIGIN_CHAIN_ID");
        address originContract = vm.envAddress("ORIGIN_CONTRACT");
        uint256 topic0 = vm.envUint("TOPIC0");
        uint256 destinationChainId = vm.envUint("DEST_CHAIN_ID");
        uint256 fund = vm.envOr("RC_FUND", uint256(0.5 ether));

        vm.startBroadcast();
        RecurringReactive rc =
            new RecurringReactive{ value: fund }(originChainId, originContract, topic0, destinationChainId);
        vm.stopBroadcast();

        return address(rc);
    }
}
