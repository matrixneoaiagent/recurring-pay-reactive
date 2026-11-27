// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Minimal ERC-20 surface used by the hub (no external dependency).
interface IERC20 {
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

/**
 * @title SubscriptionHub
 * @notice Origin-side (Base Sepolia) recurring-payment plans.
 *
 * A subscriber creates a plan and approves this hub for the plan token. The hub
 * emits `Due(...)` when a period elapses (`markDue`, permissionless) or when the
 * subscriber asks for an immediate pull (`payNow`). A Reactive
 * contract on Lasna observes `Due(...)` and requests a callback that lands in
 * `RecurringCallback`, which is the only address allowed to call
 * `executePull(...)`.
 *
 * @dev The hub is the trust boundary: it never trusts the callback payload on
 *      its own. Every field is checked against the stored plan and every
 *      `(planId, nonce)` pair can be executed at most once.
 */
contract SubscriptionHub {
    struct Plan {
        address subscriber;
        address merchant;
        address token;
        uint96 amount;
        uint64 periodSeconds;
        uint64 nextDue;
        uint64 createdAt;
        uint256 dueNonce;
        uint256 lastExecutedNonce;
        bool active;
    }

    /// @notice Shortest allowed period. Kept low so a testnet demo can run fast.
    uint64 public constant MIN_PERIOD_SECONDS = 30;
    uint64 public constant MAX_PERIOD_SECONDS = 365 days;

    address public owner;
    address public callback;
    uint256 public planCount;

    mapping(uint256 planId => Plan) public plans;
    mapping(uint256 planId => mapping(uint256 nonce => bool)) public executed;

    event PlanCreated(
        uint256 indexed planId,
        address indexed subscriber,
        address indexed merchant,
        address token,
        uint256 amount,
        uint64 periodSeconds,
        uint64 firstDue
    );

    /// @notice The canonical event watched by the Reactive contract.
    /// @dev topic0 = keccak256("Due(uint256,address,address,uint256,address,uint256)")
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

    event PlanCancelled(uint256 indexed planId, address indexed subscriber);
    event CallbackUpdated(address indexed previousCallback, address indexed newCallback);
    event OwnerUpdated(address indexed previousOwner, address indexed newOwner);

    error NotOwner(address caller);
    error NotCallback(address caller);
    error NotSubscriber(address caller);
    error ZeroAddress();
    error InvalidAmount();
    error InvalidPeriod(uint256 periodSeconds);
    error PlanNotActive(uint256 planId);
    error PlanNotDue(uint256 planId, uint256 dueAt);
    error NonceNotExecutable(uint256 planId, uint256 nonce);
    error PayloadMismatch();
    error TransferFailed();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    constructor(address owner_) {
        if (owner_ == address(0)) revert ZeroAddress();
        owner = owner_;
        emit OwnerUpdated(address(0), owner_);
    }

    // ---------------------------------------------------------------------
    // Subscriber actions
    // ---------------------------------------------------------------------

    /**
     * @notice Creates a recurring plan. The caller becomes the subscriber.
     * @param token ERC-20 pulled on every payment.
     * @param merchant Recipient of every payment.
     * @param amount Amount per period, in token base units.
     * @param periodSeconds Seconds between periods (30s .. 365d).
     * @return planId Monotonic plan identifier.
     */
    function createPlan(address token, address merchant, uint256 amount, uint64 periodSeconds)
        external
        returns (uint256 planId)
    {
        if (token == address(0) || merchant == address(0)) revert ZeroAddress();
        if (amount == 0 || amount > type(uint96).max) revert InvalidAmount();
        if (periodSeconds < MIN_PERIOD_SECONDS || periodSeconds > MAX_PERIOD_SECONDS) {
            revert InvalidPeriod(periodSeconds);
        }

        planId = ++planCount;
        uint64 firstDue = uint64(block.timestamp) + periodSeconds;
        plans[planId] = Plan({
            subscriber: msg.sender,
            merchant: merchant,
            token: token,
            amount: uint96(amount),
            periodSeconds: periodSeconds,
            nextDue: firstDue,
            createdAt: uint64(block.timestamp),
            dueNonce: 0,
            lastExecutedNonce: 0,
            active: true
        });

        emit PlanCreated(planId, msg.sender, merchant, token, amount, periodSeconds, firstDue);
    }

    /// @notice Cancels a plan. Only the subscriber can cancel.
    function cancelPlan(uint256 planId) external {
        Plan storage plan = plans[planId];
        if (plan.subscriber != msg.sender) revert NotSubscriber(msg.sender);
        if (!plan.active) revert PlanNotActive(planId);
        plan.active = false;
        emit PlanCancelled(planId, msg.sender);
    }

    // ---------------------------------------------------------------------
    // Due signals
    // ---------------------------------------------------------------------

    /**
     * @notice Permissionless keeper poke. Emits `Due` once per elapsed period.
     * @dev The next due time is advanced optimistically. If the callback cannot
     *      settle (for example the allowance was revoked), the subscriber can
     *      restore the allowance and call `payNow` for an immediate retry.
     */
    function markDue(uint256 planId) external returns (uint256 nonce) {
        Plan storage plan = plans[planId];
        if (!plan.active) revert PlanNotActive(planId);
        if (block.timestamp < plan.nextDue) revert PlanNotDue(planId, plan.nextDue);
        nonce = _emitDue(planId, plan);
    }

    /**
     * @notice Immediate payment request by the subscriber.
     * @dev Useful for the first payment and for retries; also shifts the next
     *      scheduled due date by one period. The merchant cannot call this:
     *      otherwise it could pull early, over and over, up to the allowance.
     */
    function payNow(uint256 planId) external returns (uint256 nonce) {
        Plan storage plan = plans[planId];
        if (!plan.active) revert PlanNotActive(planId);
        if (msg.sender != plan.subscriber) revert NotSubscriber(msg.sender);
        nonce = _emitDue(planId, plan);
    }

    function _emitDue(uint256 planId, Plan storage plan) internal returns (uint256 nonce) {
        nonce = ++plan.dueNonce;
        plan.nextDue = uint64(block.timestamp) + plan.periodSeconds;
        emit Due(planId, plan.subscriber, plan.merchant, plan.amount, plan.token, nonce);
    }

    // ---------------------------------------------------------------------
    // Callback execution
    // ---------------------------------------------------------------------

    /**
     * @notice Executes a due pull. Callable only by the configured callback
     *         contract, which is itself restricted to the Reactive callback
     *         proxy and the registered Reactive contract.
     */
    function executePull(
        uint256 planId,
        address subscriber,
        address merchant,
        uint256 amount,
        address token,
        uint256 nonce
    ) external {
        if (msg.sender != callback) revert NotCallback(msg.sender);

        Plan storage plan = plans[planId];
        if (!plan.active) revert PlanNotActive(planId);
        if (plan.subscriber != subscriber || plan.merchant != merchant || plan.token != token || plan.amount != amount) revert PayloadMismatch();
        if (nonce == 0 || nonce > plan.dueNonce || executed[planId][nonce]) {
            revert NonceNotExecutable(planId, nonce);
        }

        // Effects before the external token call (checks-effects-interactions).
        executed[planId][nonce] = true;
        if (nonce > plan.lastExecutedNonce) plan.lastExecutedNonce = nonce;

        if (!IERC20(token).transferFrom(subscriber, merchant, amount)) revert TransferFailed();

        emit Paid(planId, subscriber, merchant, amount, token, nonce, uint64(block.timestamp));
    }

    // ---------------------------------------------------------------------
    // Administration
    // ---------------------------------------------------------------------

    /// @notice Sets the only address allowed to call `executePull`.
    function setCallback(address callback_) external onlyOwner {
        if (callback_ == address(0)) revert ZeroAddress();
        emit CallbackUpdated(callback, callback_);
        callback = callback_;
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        emit OwnerUpdated(owner, newOwner);
        owner = newOwner;
    }

    /// @notice Number of `Due` signals emitted for a plan so far.
    function dueNonce(uint256 planId) external view returns (uint256) {
        return plans[planId].dueNonce;
    }

    /// @notice Whether a given `(planId, nonce)` has already been paid.
    function isExecuted(uint256 planId, uint256 nonce) external view returns (bool) {
        return executed[planId][nonce];
    }
}
