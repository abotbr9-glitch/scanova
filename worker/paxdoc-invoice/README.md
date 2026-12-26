# PAXDOC invoice Worker

Deployed as `paxdoc-invoice` at
`https://paxdoc-invoice.paxdoc-sultan509.workers.dev`
(`/health`, `POST /extract`).

The Gemini key is **only** the Worker secret `GEMINI_API_KEY`. It is
never in the app or this repository. Until that secret is set, the
Worker returns `503 not_configured` and the app extracts on-device.

## One remaining step (owner, once)

Cloudflare dashboard → Workers & Pages → `paxdoc-invoice` →
Settings → Variables and Secrets → Add → type **Secret** →
name `GEMINI_API_KEY` → paste the free Gemini API key → Deploy.
Then `GET /health` must show `"configured":true`.

Optional variable `GEMINI_MODEL` overrides the default
`gemini-flash-latest`. Free-tier quota is small; when it ends the
Worker returns `429 quota_exceeded` and the app falls back on-device.
Upgrade the Gemini key to a paid tier when usage grows.
