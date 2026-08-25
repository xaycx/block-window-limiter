# ABI notes

## Core call

`tryAction()` returns `(bool allowed, uint32 remaining, uint256 resetBlock)`. It does not revert when the caller is over budget; `allowed` is `false` and `remaining` is `0`.

## Events

- `ActionAllowed(address indexed account, uint32 used, uint32 remaining, uint256 resetBlock)`
- `ActionThrottled(address indexed account, uint32 limit, uint256 resetBlock)`
- `AccountPolicyUpdated(address indexed account, bool enabled, uint32 limit, uint32 windowBlocks)`
- `DefaultPolicyUpdated(uint32 limit, uint32 windowBlocks)`
- `AdminTransferred(address indexed previousAdmin, address indexed newAdmin)`
- `PausedSet(bool paused)`

## Errors

- `ZeroAddress()`
- `InvalidPolicy()`
- `Unauthorized()`
- `BatchLengthMismatch()`

## Storage map

`_buckets` maps an address to a `Bucket { uint64 windowStart; uint32 used; }`.
`_accountPolicies` maps an address to a `Policy { uint32 limit; uint32 windowBlocks; bool enabled; }`.

The default policy is stored separately. A custom policy only applies while `enabled` is true.

## Window reset

Windows are lazy. The bucket resets on the first call at or after `windowStart + windowBlocks`. A view call does not mutate the stored bucket.
