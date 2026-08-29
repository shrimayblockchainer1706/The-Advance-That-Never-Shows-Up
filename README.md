# Commission Escrow — "The Advance That Never Shows Up"

A collector commissions an artisan for a piece of art. Neither trusts a middleman,
so the payment is locked on-chain at creation and only released once delivery is
confirmed — with a neutral arbiter for disputes and an automatic refund if the
deadline passes with no delivery.

## Lifecycle

### Happy path: creation → delivery → release

1. **Create** — `createCommission(artisan, arbiter, deadline)` is `payable`. The
   exact `msg.value` is locked into the contract (never a caller-supplied
   argument) and the commission starts in `Created`.
2. **Confirm delivery** — the artisan calls `confirmDelivery(id)`, moving the
   commission to `DeliveryConfirmed`. This is the only gate before release.
3. **Release** — the artisan calls `release(id)`, which pays them the full
   escrowed amount and moves the commission to `Released`.

### Alternate path: timeout → refund

If the deadline passes without delivery being confirmed, the collector calls
`refund(id)`. The contract requires:

- caller is the collector,
- the deadline has passed, and
- delivery was never confirmed.

The funds return to the collector and the commission moves to `Refunded`.

### Alternate path: dispute → arbiter resolution

At any point while active (`Created` or `DeliveryConfirmed`), the collector or
artisan may call `raiseDispute(id)`, moving to `Disputed`. Neither party can
resolve it themselves — only the neutral `arbiter` (a third address distinct
from both) can call `resolveDispute(id, payArtisan)` to route the funds to
whichever side they decide.

Once a commission reaches `Released` or `Refunded`, calling `release`, `refund`,
or `resolveDispute` on it again reverts — no double payouts are possible.

## States

```
Created ──confirmDelivery──> DeliveryConfirmed ──release──> Released
   │                              │
   │ refund (after deadline)      │
   └────────────> Refunded        │
                                  └──release/refund/dispute──> Disputed ──arbiter──> Released | Refunded
```

## Why this is safe

- **CEI (checks-effects-interactions):** every function that sends value
  (`release`, `refund`, `resolveDispute`, and even `createCommission`) updates
  the terminal state *before* the external `.call`. A reentrant caller can never
  observe or re-enter a non-terminal state.
- **ReentrancyGuard:** all value-moving functions are `nonReentrant`, a second
  layer of defense even if CEI were ever violated.
- **Access control per function:**
  - `release` — artisan only, and only in `DeliveryConfirmed`. The collector can
    never force release without a confirmed delivery.
  - `refund` — collector only, only after the deadline, only if undelivered.
  - `confirmDelivery` — artisan only.
  - `resolveDispute` — arbiter only (a third address distinct from both parties).
  - `raiseDispute` — collector or artisan.
- **No caller-supplied amounts:** the escrowed amount always comes from
  `msg.value` at creation.

## Build & test

This project depends on git submodules (OpenZeppelin Contracts and forge-std).
After cloning, initialize them first — `forge build` will fail without them:

```shell
git submodule update --init --recursive
```

Then build and test:

```shell
forge build
forge test -vvv
```
