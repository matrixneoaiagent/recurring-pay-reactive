// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

/// @notice Minimal stand-in for the Omni system contract, etched at 0x8888…8888.
contract MockSystem {
    uint256 public subscribeCount;
    uint256 public unsubscribeCount;
    uint256 public lastChainId;
    address public lastContract;
    uint256 public lastTopic0;

    uint256 public callbackCount;
    uint256 public lastDestChainId;
    address public lastRecipient;
    uint64 public lastGasLimit;
    bytes public lastPayload;

    function subscribe(uint256 chainId_, address contract_, uint256 topic0_, uint256, uint256, uint256) external {
        subscribeCount++;
        lastChainId = chainId_;
        lastContract = contract_;
        lastTopic0 = topic0_;
    }

    function unsubscribe(uint256, address, uint256, uint256, uint256, uint256) external {
        unsubscribeCount++;
    }

    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 calldata config_) external {
        callbackCount++;
        lastDestChainId = config_.chainId;
        lastRecipient = config_.recipient;
        lastGasLimit = config_.gasLimit;
        lastPayload = config_.payload;
    }

    function debt(address) external pure returns (uint256) {
        return 0;
    }
}
