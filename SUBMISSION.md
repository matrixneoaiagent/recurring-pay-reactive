# DoraHacks submission — Recurring Pay

**Reactive Omni Buildathon · Track: Set It and Forget It**

> **Track fit in one sentence:** Recurring Pay is the literal "set it and forget
> it" primitive — the subscriber approves a token once, and a Reactive contract
> turns every due period into an executed payment with no keeper, cron job or
> off-chain signer.

## Short description (paste into DoraHacks)

Recurring Pay lets anyone create an on-chain subscription with a single token
approval. The subscriber calls `createPlan(token, merchant, amount, period)` and
`approve` once. When a period is due, `SubscriptionHub` emits `Due(...)` on Base
Sepolia. A Reactive contract on Lasna observes that event, validates the plan
payload and requests a callback on Base Sepolia. The callback — guarded by both
the official proxy and the registered Reactive contract — calls
`executePull(...)`, which transfers the token through the existing allowance and
emits `Paid(...)`.

The result is a complete origin → Reactive → callback loop with no keeper
infrastructure: the only recurring authority is the ERC-20 allowance, and every
payment is bounded by the plan's merchant, amount, token and period. The
repository includes the origin hub, the Omni Reactive contract, the Omni
callback receiver, a self-contained mock stablecoin with a faucet, 28 Foundry
tests, deploy scripts and a one-command demo that prints all three explorer
links and JSON receipts.

## Links

| Item | Value |
|---|---|
| Repository | https://github.com/matrixneoaiagent/recurring-pay-reactive |
| Demo video (<3 min) | https://matrixneoaiagent.github.io/demo-media/recurring-pay.mp4 |
| Live page | https://matrixneoaiagent.github.io/recurring-pay-reactive/ |
| Track | **Set It and Forget It** |
| Origin / destination | Base Sepolia, chain **84532** |
| Reactive network | Lasna, chain **5318007** |

## Deployed addresses

| Contract | Network | Address |
|---|---|---|
| `SubscriptionHub` | Base Sepolia (84532) | `0x5a9e9a5944187A3f9630D44e8dB9d203f99137b4` |
| `RecurringReactive` | Lasna (5318007) | `0x8339aCe7B857Eb78C7318a5BC9122748bC21b467` |
| `RecurringCallback` | Base Sepolia (84532) | `0x6Db9e2FdCf1409766d5d2788b4F58D8B6B4cDfB9` |
| `MockUSD` (demo token) | Base Sepolia (84532) | `0xe8685984878b59C294b58e57e123263eF7eC3d22` |
| Callback proxy (official) | Base Sepolia (84532) | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |

## The three transactions (Execution proof)

| Hop | Chain | Transaction | Explorer |
|---|---|---|---|
| Origin: `payNow` → `Due` | Base Sepolia | `0x38a845a4e2f2906c91a99ae8323085e4947f740324bd8931f89f69109a6afd95` | https://sepolia.basescan.org/tx/0x38a845a4e2f2906c91a99ae8323085e4947f740324bd8931f89f69109a6afd95 |
| Reactive: `react` → `requestCallbackV_1_0` | Lasna | `0x78b123059012f33466afdc03a9aedf67f466600861b4cd91bb59a07c58fee6d2` | https://lasna.reactscan.net/tx/0x78b123059012f33466afdc03a9aedf67f466600861b4cd91bb59a07c58fee6d2 |
| Callback: `executeRecurring` → `Paid` | Base Sepolia | `0xa15ca18f79b0532f363028a7ecd4a63b449d1bac0e7338b942307f8e051c0b56` | https://sepolia.basescan.org/tx/0xa15ca18f79b0532f363028a7ecd4a63b449d1bac0e7338b942307f8e051c0b56 |

Supporting hashes:

| Step | Chain | Transaction |
|---|---|---|
| `createPlan` (plan #1, 25 MockUSD / 60 s) | Base Sepolia | `0x8e77052471a4aff2dff7b6bb5b638f395d29069a858a488cb10bd9ce603e61ed` |
| `approve` (300 MockUSD allowance) | Base Sepolia | `0x1a640c35d45ca3f914b3651d3c26bbcd18c81ba9ba3c8be9041569b1316345ac` |
| Second cycle `payNow` (latency run) | Base Sepolia | `0xd875aab308b191676ab0247cf1bc149f6d39833816a61c5b744f3820e3df35b4` |

## Measured result

- After the first loop, the merchant `0x83AC…Ee21` held **25.000000 MockUSD**
  and the plan showed `dueNonce=1`, `lastExecutedNonce=1`.
- A second cycle measured **3.44 s wall-clock** from sending `payNow` to the
  merchant balance increasing (poll interval 1 s, so the true figure is
  ≤3.44 s), with no keeper and no off-chain signer.
- The Reactive contract spent ≈0.0175 lREACT per reaction.
