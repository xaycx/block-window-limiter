# Storage layout

The contract uses two storage maps plus the default policy.

## Bucket map

`mapping(address => Bucket) _buckets`

- `windowStart`: start block of the stored window, stored as `uint64`.
- `used`: admitted actions in that window, stored as `uint32`.

## Policy map

`mapping(address => Policy) _accountPolicies`

- `limit`: maximum admitted actions per window.
- `windowBlocks`: window length in blocks.
- `enabled`: true when the custom policy overrides the default.

## Reset rule

A bucket is stale when `windowStart == 0` or `block.number >= windowStart + windowBlocks`. The next `tryAction()` rewrites `windowStart` and clears `used`.
