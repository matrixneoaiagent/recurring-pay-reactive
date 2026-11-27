// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";

interface IRecurringHub {
    function executePull(
        uint256 planId,
        address subscriber,
        address merchant,
        uint256 amount,
        address token,
        uint256 nonce
    ) external;
}

/**
 * @title RecurringCallback
 * @notice Destination-side (Base Sepolia) receiver for RecurringReactive callbacks.
 *
 * Two independent guards protect the entry point:
 *  - `onlyServiceProvider`: msg.sender must be the official callback proxy.
 *  - `onlyCallbackSender(rc)`: the address injected into the payload must be the
 *    RecurringReactive contract registered at deployment.
 *
 * After both pass, the callback forwards the exact plan data to the hub, which
 * re-validates it against storage and performs the ERC-20 pull.
 */
contract RecurringCallback is AbstractCallback {
    IRecurringHub public immutable hub;

    /// @notice Last successfully settled nonce per plan (receipt index).
    mapping(uint256 planId => uint256 nonce) public lastNonce;

    event CallbackExecuted(
        uint256 indexed planId,
        address indexed subscriber,
        address indexed merchant,
        uint256 amount,
        address token,
        uint256 nonce,
        address reactiveContract
    );

    error ZeroAddress();

    constructor(IPayable callbackProxy_, address reactiveContract_, address hub_)
        payable
        AbstractCallback(callbackProxy_, reactiveContract_)
    {
        if (address(callbackProxy_) == address(0) || reactiveContract_ == address(0) || hub_ == address(0)) {
            revert ZeroAddress();
        }
        hub = IRecurringHub(hub_);
    }

    /**
     * @notice Called by the callback proxy after a `Due` reaction.
     * @param rc Reactive contract address injected by the system into the first
     *           payload slot. Must equal the address fixed at deployment.
     */
    function executeRecurring(
        address rc,
        uint256 planId,
        address subscriber,
        address merchant,
        uint256 amount,
        address token,
        uint256 nonce
    ) external onlyServiceProvider onlyCallbackSender(rc) {
        hub.executePull(planId, subscriber, merchant, amount, token, nonce);
        lastNonce[planId] = nonce;
        emit CallbackExecuted(planId, subscriber, merchant, amount, token, nonce, rc);
    }
}
