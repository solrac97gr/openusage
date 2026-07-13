# MiniMax

Tracks [MiniMax](https://platform.minimax.io) Coder Plan (Token Plan) usage quotas for coding subscriptions.

## What it tracks

| Metric | Meaning |
|---|---|
| Session | 5-hour rolling window usage (percentage) |
| Weekly | 7-day rolling window usage (percentage) |

Both meters read the Coder Plan's primary (`general`) model quota.

## Where credentials come from

MiniMax has no companion CLI/app that OpenUsage can reuse a credential from, so you supply your Coder
Plan Subscription Key. OpenUsage reads it from the first place it finds one, in this order:

1. `~/.config/openusage/minimax.json` — `{"apiKey":"…"}` (the file Settings writes to)
2. `~/.config/minimax/key.json`
3. The `MINIMAX_API_KEY` environment variable

You can also add and rotate the key from **Settings → API Keys** without touching a file. Either way,
nothing leaves your Mac except the same API call MiniMax's own console makes.

## Setup

1. [Subscribe to a MiniMax Coder / Token Plan](https://platform.minimax.io/subscribe/token-plan) and get
   your Subscription Key from the
   [MiniMax console](https://platform.minimax.io/user-center/basic-information/interface-key).
2. Add the key to OpenUsage via **Settings → API Keys**, **or** export it:

```bash
export MINIMAX_API_KEY="YOUR_API_KEY"
```

3. MiniMax appears on the dashboard and (after you star a metric) the menu bar on the next refresh.

## Under the hood

One undocumented internal endpoint MiniMax's own Coder Plan console uses:

- `GET https://api.minimax.io/v1/api/openplatform/coding_plan/remains` — the per-model quota windows,
  authenticated with the Subscription Key as a bearer token.

The response carries a `model_remains` array. OpenUsage reads the primary (`general`) model entry and
builds the Session meter from its 5-hour interval window and the Weekly meter from its 7-day window.
Reset times come back as epoch milliseconds. Missing required usage values are reported as an invalid
response instead of being shown as zero.

> **Note:** this endpoint is served for the international host (`api.minimax.io`). The China platform
> (`api.minimaxi.com`) is not currently supported.

## Troubleshooting

- **"No MiniMax API key"** — add a key in Settings → API Keys, or export `MINIMAX_API_KEY`.
- **"MiniMax API key invalid"** — the key was rejected (401/403). Regenerate it in the
  [MiniMax console](https://platform.minimax.io/user-center/basic-information/interface-key).
- **"No active MiniMax Coder Plan"** (amber notice by the name) — the key is valid, but the account has
  no active Coder Plan (the endpoint reports no provisioned quota), so there's nothing to meter.
  Subscribe at [platform.minimax.io](https://platform.minimax.io/subscribe/token-plan); usage appears
  once your plan is active.
- **Meters show "No usage data"** — you have a plan, but the endpoint returned no usable windows yet.
