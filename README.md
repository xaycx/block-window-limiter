# block-window-limiter

A self-contained Solidity rate limiter that tracks per-address usage in
block-based windows. Calls are admitted through `tryAction()`, which returns
a boolean instead of reverting when the caller is over budget.

Each address uses the default policy unless an admin assigns a custom limit
and window. Buckets reset lazily on the first call after the window expires.

```sh
solc --bin --abi BlockWindowRateLimit.sol
```
