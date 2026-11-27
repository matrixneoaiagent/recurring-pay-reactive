// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

/**
 * @title RecurringReactive
 * @notice Reactive Network (Lasna, chain 5318007) watcher for `SubscriptionHub.Due`.
 *
 * The contract subscribes to one origin contract and one topic0. Topics 1..3 are
 * left as `REACTIVE_IGNORE` so a single subscription covers every plan; the
 * plan data is read from topic1..3 and from the log data:
 *
 *   Due(uint256 indexed planId, address indexed subscriber,
 *       address indexed merchant, uint256 amount, address token, uint256 nonce)
 *
 * For every valid `Due` it requests a V_1_0 callback to the Base Sepolia
 * callback contract. The first payload argument is replaced by the Reactive
 * contract address (passed as `address(0)` here), which the callback uses for
 * authentication.
 *
 * Duplicate log deliveries are collapsed by a per-plan `(planId, nonce)` map;
 * the network does not deduplicate. A short per-plan cooldown additionally
 * throttles bursts of distinct nonces and can be set to 0 by the owner.
 */
contract RecurringReactive is AbstractReactive {
    /// @notice Gas reserved for the destination callback. The proxy overhead is
    ///         charged on top, so keep this well above a plain ERC-20 pull.
    uint64 public constant CALLBACK_GAS_LIMIT = 500_000;

    uint64 public constant MAX_REACTION_COOLDOWN = 1 days;

    address public immutable owner;
    uint256 public immutable originChainId;
    address public immutable originContract;
    uint256 public immutable topic0;
    uint256 public immutable destinationChainId;

    address public callback;
    uint64 public reactionCooldown = 10;
    bool public paused;

    /// @notice Last time a callback was requested for a plan (0 = never).
    mapping(uint256 planId => uint256 timestamp) public lastReactionAt;

    /// @notice Whether a `(planId, nonce)` has already produced a callback request.
    mapping(uint256 planId => mapping(uint256 nonce => bool)) public processedNonce;

    event CallbackUpdated(address indexed previousCallback, address indexed newCallback);
    event CooldownUpdated(uint64 previousCooldown, uint64 newCooldown);
    event Paused();
    event Resumed();

    /// @notice Emitted on every reaction so the demo can locate the Lasna tx.
    event ReactionRequested(
        uint256 indexed planId,
        uint256 indexed nonce,
        bytes32 indexed originTxHash,
        uint256 destinationChainId,
        address callback,
        bytes32 payloadHash
    );

    error NotOwner(address caller);
    error ZeroAddress();
    error InvalidCooldown(uint64 cooldown);

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    /**
     * @param originChainId_ Chain id that emits `Due` (Base Sepolia = 84532).
     * @param originContract_ `SubscriptionHub` address on the origin chain.
     * @param topic0_ keccak256 of the canonical `Due` signature.
     * @param destinationChainId_ Chain id that receives the callback (Base Sepolia = 84532).
     */
    constructor(uint256 originChainId_, address originContract_, uint256 topic0_, uint256 destinationChainId_) payable {
        if (originContract_ == address(0)) revert ZeroAddress();

        owner = msg.sender;
        originChainId = originChainId_;
        originContract = originContract_;
        topic0 = topic0_;
        destinationChainId = destinationChainId_;

        _subscribe();
    }

    /**
     * @inheritdoc IReactive
     * @dev Only the system contract can call this. Invalid logs return early
     *      instead of reverting: a reverted reaction is still charged.
     */
    function react(LogRecord calldata log_) external onlySystem {
        if (log_.chainId != originChainId) return;
        if (log_.contractAddress != originContract) return;
        if (log_.topic0 != topic0) return;

        // Indexed parameters arrive as topics; the rest is ABI-encoded data.
        uint256 planId = log_.topic1;
        address subscriber = address(uint160(log_.topic2));
        address merchant = address(uint160(log_.topic3));
        (uint256 amount, address token, uint256 nonce) = abi.decode(log_.data, (uint256, address, uint256));

        if (planId == 0 || subscriber == address(0) || merchant == address(0)) return;
        if (token == address(0) || amount == 0 || nonce == 0) return;

        address callback_ = callback;
        if (callback_ == address(0) || paused) return;

        // The network can deliver the same log twice; a nonce is processed once.
        if (processedNonce[planId][nonce]) return;

        uint256 last = lastReactionAt[planId];
        if (last != 0 && block.timestamp < last + reactionCooldown) return;

        processedNonce[planId][nonce] = true;
        lastReactionAt[planId] = block.timestamp;

        bytes memory payload = abi.encodeWithSignature(
            "executeRecurring(address,uint256,address,address,uint256,address,uint256)",
            address(0), // replaced by the Reactive contract address by the system
            planId,
            subscriber,
            merchant,
            amount,
            token,
            nonce
        );

        emit ReactionRequested(planId, nonce, bytes32(log_.txHash), destinationChainId, callback_, keccak256(payload));

        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: destinationChainId, recipient: callback_, gasLimit: CALLBACK_GAS_LIMIT, payload: payload
            })
        );
    }

    // ---------------------------------------------------------------------
    // Administration
    // ---------------------------------------------------------------------

    function setCallback(address callback_) external onlyOwner {
        if (callback_ == address(0)) revert ZeroAddress();
        emit CallbackUpdated(callback, callback_);
        callback = callback_;
    }

    function setReactionCooldown(uint64 cooldown_) external onlyOwner {
        if (cooldown_ > MAX_REACTION_COOLDOWN) revert InvalidCooldown(cooldown_);
        emit CooldownUpdated(reactionCooldown, cooldown_);
        reactionCooldown = cooldown_;
    }

    /// @notice Stops reactions and stops paying for them.
    function pause() external onlyOwner {
        _unsubscribe();
        paused = true;
        emit Paused();
    }

    /// @notice Settles outstanding debt, then re-subscribes. Fund the contract
    ///         (`--value` at deploy, or a plain transfer) before calling.
    function resume() external payable onlyOwner {
        _coverDebt();
        _subscribe();
        paused = false;
        emit Resumed();
    }

    // `subscribe` and `unsubscribe` must use identical criteria: an unsubscribe
    // that differs from the original subscription is a no-op.
    function _subscribe() internal {
        SYSTEM.subscribe(originChainId, originContract, topic0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function _unsubscribe() internal {
        SYSTEM.unsubscribe(originChainId, originContract, topic0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }
}
