// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title Block Window Rate Limit
/// @notice Throttles actions per address using lazy, block-based windows.
/// @dev The contract keeps one bucket per address and one policy per address.
///      A missing account policy falls back to the default policy.
contract BlockWindowRateLimit {
    /// @notice Policy applied to an address unless a custom policy is enabled.
    struct Policy {
        uint32 limit;
        uint32 windowBlocks;
        bool enabled;
    }

    /// @notice Input payload used by batch policy updates.
    struct PolicyInput {
        uint32 limit;
        uint32 windowBlocks;
    }

    /// @notice Per-address usage bucket.
    struct Bucket {
        uint64 windowStart;
        uint32 used;
    }

    /// @notice Emitted when the admin role changes.
    event AdminTransferred(address indexed previousAdmin, address indexed newAdmin);

    /// @notice Emitted when the paused flag changes.
    event PausedSet(bool paused);

    /// @notice Emitted when the default policy changes.
    event DefaultPolicyUpdated(uint32 limit, uint32 windowBlocks);

    /// @notice Emitted when an account policy is set or cleared.
    event AccountPolicyUpdated(address indexed account, bool enabled, uint32 limit, uint32 windowBlocks);

    /// @notice Emitted when an action is admitted.
    event ActionAllowed(address indexed account, uint32 used, uint32 remaining, uint256 resetBlock);

    /// @notice Emitted when an action is rejected by the limiter.
    event ActionThrottled(address indexed account, uint32 limit, uint256 resetBlock);

    /// @notice Thrown when a zero address is supplied.
    error ZeroAddress();

    /// @notice Thrown when a policy has a zero limit or zero window.
    error InvalidPolicy();

    /// @notice Thrown when a caller is not the admin.
    error Unauthorized();

    /// @notice Thrown when batch input lengths differ.
    error BatchLengthMismatch();

    /// @notice Current admin address.
    address public admin;

    /// @notice When true, tryAction returns false for every caller.
    bool public paused;

    /// @notice Default policy for accounts without a custom policy.
    Policy public defaultPolicy;

    /// @dev Usage buckets keyed by account.
    mapping(address => Bucket) private _buckets;

    /// @dev Custom policies keyed by account.
    mapping(address => Policy) private _accountPolicies;

    /// @notice Restricts a function to the current admin.
    modifier onlyAdmin() {
        if (msg.sender != admin) revert Unauthorized();
        _;
    }

    /// @notice Deploys the limiter with an initial default policy.
    /// @param limit_ Maximum admitted actions per window.
    /// @param windowBlocks_ Window length in blocks.
    constructor(uint32 limit_, uint32 windowBlocks_) {
        if (limit_ == 0 || windowBlocks_ == 0) revert InvalidPolicy();
        admin = msg.sender;
        defaultPolicy = Policy({limit: limit_, windowBlocks: windowBlocks_, enabled: true});
        emit AdminTransferred(address(0), msg.sender);
        emit DefaultPolicyUpdated(limit_, windowBlocks_);
    }

    /// @notice Attempts to consume one action for the caller.
    /// @return allowed True when the action was admitted.
    /// @return remaining Actions left in the current window after this call.
    /// @return resetBlock Block at which the current window expires.
    function tryAction() external returns (bool allowed, uint32 remaining, uint256 resetBlock) {
        if (paused) {
            return (false, 0, 0);
        }
        return _tryAction(msg.sender);
    }

    /// @notice Transfers the admin role.
    /// @param newAdmin Address that receives the admin role.
    function transferAdmin(address newAdmin) external onlyAdmin {
        if (newAdmin == address(0)) revert ZeroAddress();
        address previous = admin;
        admin = newAdmin;
        emit AdminTransferred(previous, newAdmin);
    }

    /// @notice Pauses or unpauses action admission.
    /// @param paused_ New paused state.
    function setPaused(bool paused_) external onlyAdmin {
        paused = paused_;
        emit PausedSet(paused_);
    }

    /// @notice Updates the default policy.
    /// @param limit_ Maximum admitted actions per window.
    /// @param windowBlocks_ Window length in blocks.
    function setDefaultPolicy(uint32 limit_, uint32 windowBlocks_) external onlyAdmin {
        _validatePolicy(limit_, windowBlocks_);
        defaultPolicy = Policy({limit: limit_, windowBlocks: windowBlocks_, enabled: true});
        emit DefaultPolicyUpdated(limit_, windowBlocks_);
    }

    /// @notice Sets a custom policy for one account.
    /// @param account Account whose policy is updated.
    /// @param limit_ Maximum admitted actions per window.
    /// @param windowBlocks_ Window length in blocks.
    function setAccountPolicy(address account, uint32 limit_, uint32 windowBlocks_) external onlyAdmin {
        if (account == address(0)) revert ZeroAddress();
        _validatePolicy(limit_, windowBlocks_);
        _accountPolicies[account] = Policy({limit: limit_, windowBlocks: windowBlocks_, enabled: true});
        emit AccountPolicyUpdated(account, true, limit_, windowBlocks_);
    }

    /// @notice Sets custom policies for many accounts in one transaction.
    /// @param accounts Accounts whose policies are updated.
    /// @param policies Policy inputs aligned by index with accounts.
    function setAccountPolicies(address[] calldata accounts, PolicyInput[] calldata policies) external onlyAdmin {
        if (accounts.length != policies.length) revert BatchLengthMismatch();
        for (uint256 i = 0; i < accounts.length; ++i) {
            address account = accounts[i];
            if (account == address(0)) revert ZeroAddress();
            PolicyInput calldata input = policies[i];
            _validatePolicy(input.limit, input.windowBlocks);
            _accountPolicies[account] = Policy({
                limit: input.limit,
                windowBlocks: input.windowBlocks,
                enabled: true
            });
            emit AccountPolicyUpdated(account, true, input.limit, input.windowBlocks);
        }
    }

    /// @notice Removes a custom policy and returns the account to the default.
    /// @param account Account whose custom policy is cleared.
    function clearAccountPolicy(address account) external onlyAdmin {
        if (account == address(0)) revert ZeroAddress();
        delete _accountPolicies[account];
        emit AccountPolicyUpdated(account, false, 0, 0);
    }

    /// @notice Returns the policy that applies to an account.
    /// @param account Account to inspect.
    /// @return policy Effective policy for the account.
    function effectivePolicy(address account) external view returns (Policy memory policy) {
        return _effectivePolicy(account);
    }

    /// @notice Returns a snapshot of an account bucket at the current block.
    /// @param account Account to inspect.
    /// @return windowStart Start block of the current or stored window.
    /// @return used Actions already used in the current window.
    /// @return remaining Actions left in the current window.
    /// @return resetBlock Block at which the current window expires.
    function bucketOf(address account)
        external
        view
        returns (uint64 windowStart, uint32 used, uint32 remaining, uint256 resetBlock)
    {
        Policy memory policy = _effectivePolicy(account);
        Bucket storage bucket = _buckets[account];
        if (policy.limit == 0 || policy.windowBlocks == 0) {
            return (bucket.windowStart, bucket.used, 0, 0);
        }
        if (_isExpired(bucket, policy.windowBlocks)) {
            return (uint64(block.number), 0, policy.limit, uint256(block.number) + policy.windowBlocks);
        }
        used = bucket.used;
        remaining = used >= policy.limit ? 0 : policy.limit - used;
        windowStart = bucket.windowStart;
        resetBlock = uint256(bucket.windowStart) + policy.windowBlocks;
    }

    /// @notice Previews whether an account could act at the current block.
    /// @param account Account to inspect.
    /// @return allowed True when a subsequent tryAction would be admitted.
    /// @return remaining Actions left before the previewed action.
    /// @return resetBlock Block at which the current window expires.
    function previewAction(address account)
        external
        view
        returns (bool allowed, uint32 remaining, uint256 resetBlock)
    {
        return _preview(account);
    }

    /// @notice Previews many accounts in one call.
    /// @param accounts Accounts to inspect.
    /// @return allowed Admission flags aligned by index.
    /// @return remaining Remaining counts aligned by index.
    /// @return resetBlocks Reset blocks aligned by index.
    function previewActions(address[] calldata accounts)
        external
        view
        returns (bool[] memory allowed, uint32[] memory remaining, uint256[] memory resetBlocks)
    {
        uint256 length = accounts.length;
        allowed = new bool[](length);
        remaining = new uint32[](length);
        resetBlocks = new uint256[](length);
        for (uint256 i = 0; i < length; ++i) {
            (allowed[i], remaining[i], resetBlocks[i]) = _preview(accounts[i]);
        }
    }

    /// @dev Applies the limiter to an account and mutates its bucket.
    function _tryAction(address account) internal returns (bool allowed, uint32 remaining, uint256 resetBlock) {
        Policy memory policy = _effectivePolicy(account);
        if (policy.limit == 0 || policy.windowBlocks == 0) {
            return (false, 0, 0);
        }
        Bucket storage bucket = _buckets[account];
        if (_isExpired(bucket, policy.windowBlocks)) {
            bucket.windowStart = uint64(block.number);
            bucket.used = 0;
        }
        resetBlock = uint256(bucket.windowStart) + policy.windowBlocks;
        if (bucket.used >= policy.limit) {
            emit ActionThrottled(account, policy.limit, resetBlock);
            return (false, 0, resetBlock);
        }
        unchecked {
            bucket.used += 1;
        }
        remaining = policy.limit - bucket.used;
        allowed = true;
        emit ActionAllowed(account, bucket.used, remaining, resetBlock);
    }

    /// @dev Shared preview logic for single and batch views.
    function _preview(address account)
        internal
        view
        returns (bool allowed, uint32 remaining, uint256 resetBlock)
    {
        if (paused) {
            return (false, 0, 0);
        }
        Policy memory policy = _effectivePolicy(account);
        if (policy.limit == 0 || policy.windowBlocks == 0) {
            return (false, 0, 0);
        }
        Bucket storage bucket = _buckets[account];
        if (_isExpired(bucket, policy.windowBlocks)) {
            return (true, policy.limit, uint256(block.number) + policy.windowBlocks);
        }
        resetBlock = uint256(bucket.windowStart) + policy.windowBlocks;
        if (bucket.used >= policy.limit) {
            return (false, 0, resetBlock);
        }
        remaining = policy.limit - bucket.used;
        allowed = true;
    }

    /// @dev Returns a custom policy when enabled, otherwise the default policy.
    function _effectivePolicy(address account) internal view returns (Policy memory policy) {
        Policy storage custom = _accountPolicies[account];
        if (custom.enabled) {
            return Policy({
                limit: custom.limit,
                windowBlocks: custom.windowBlocks,
                enabled: true
            });
        }
        return defaultPolicy;
    }

    /// @dev Checks whether a bucket has no active window at the current block.
    function _isExpired(Bucket storage bucket, uint32 windowBlocks) internal view returns (bool) {
        if (bucket.windowStart == 0) {
            return true;
        }
        return block.number >= uint256(bucket.windowStart) + windowBlocks;
    }

    /// @dev Reverts when a limit or window is zero.
    function _validatePolicy(uint32 limit_, uint32 windowBlocks_) internal pure {
        if (limit_ == 0 || windowBlocks_ == 0) revert InvalidPolicy();
    }
}
