---
name: solidity-escrow
description: Use when writing or reviewing Solidity escrow/payment contracts. Covers reentrancy guards, checks-effects-interactions, access control, dispute arbitration, and timeout/refund logic.
---

When writing or reviewing escrow contracts for this project:

- Follow checks-effects-interactions: update state (status/balance) BEFORE making any external call (`.transfer`, `.call{value:}`).
- Use OpenZeppelin's `ReentrancyGuard` (`nonReentrant` modifier) on any function that sends value.
- Gate fund release behind an explicit state enum (e.g. Created, DeliveryConfirmed, Released, Refunded, Disputed) — never a simple boolean.
- The collector alone must NEVER be able to trigger release without delivery confirmation.
- Disputes must require a third address (arbiter) distinct from both collector and artisan — no unilateral resolution.
- Every timeout/deadline path must have a working refund function, reachable and testable with `vm.warp()`.
- The stored commission amount must come from `msg.value` at creation time, never a caller-supplied argument.
- Once a commission reaches a terminal state (Released or Refunded), calling release/refund again must revert or no-op — no double spending.
- Never commit private keys, API keys, or RPC URLs with embedded credentials into any tracked file.
