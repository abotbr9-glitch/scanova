// PAXDOC optional Gemini invoice extraction worker.
// The Gemini key lives ONLY as the GEMINI_API_KEY Worker secret.
// It is never in the app, this repository, or any response.
const MAX_PAGES = 8;
const MAX_BODY_BYTES = 12 * 1024 * 1024;
const hits = new Map();

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

function rateLimited(request) {
  const ip = request.headers.get("cf-connecting-ip") || "unknown";
  const now = Date.now();
  const windowMs = 60 * 1000;
  const recent = (hits.get(ip) || []).filter((t) => now - t < windowMs);
  recent.push(now);
  hits.set(ip, recent);
  if (hits.size > 5000) hits.clear();
  return recent.length > 10;
}

const FIELD = {
  type: "OBJECT",
  properties: {
    key: { type: "STRING", nullable: true },
    label: { type: "STRING" },
    value: { type: "STRING" },
  },
  required: ["label", "value"],
};
const SCHEMA = {
  type: "OBJECT",
  properties: {
    documentType: { type: "STRING", nullable: true },
    storeName: { type: "STRING", nullable: true },
    invoiceNumber: { type: "STRING", nullable: true },
    dateText: { type: "STRING", nullable: true },
    total: { type: "NUMBER", nullable: true },
    tax: { type: "NUMBER", nullable: true },
    phone: { type: "STRING", nullable: true },
    confidence: { type: "NUMBER", nullable: true },
    warnings: { type: "ARRAY", items: { type: "STRING" } },
    summary: { type: "ARRAY", items: FIELD },
    items: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          name: { type: "STRING" },
          quantity: { type: "STRING", nullable: true },
          unitPrice: { type: "STRING", nullable: true },
          amount: { type: "STRING", nullable: true },
          raw: { type: "STRING" },
        },
        required: ["name", "raw"],
      },
    },
    sections: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          pageNumber: { type: "INTEGER" },
          title: { type: "STRING", nullable: true },
          fields: { type: "ARRAY", items: FIELD },
          lines: { type: "ARRAY", items: { type: "STRING" } },
        },
        required: ["pageNumber", "fields", "lines"],
      },
    },
    invoicePages: { type: "ARRAY", items: { type: "INTEGER" } },
  },
  required: ["warnings", "summary", "items", "sections", "invoicePages"],
};

const PROMPT = `You extract invoice/financial-document data from page images for the PAXDOC app.
Rules, no exceptions:
- Read Arabic and English exactly as printed. Never invent, translate names, or silently fix numbers.
- If a value is unreadable or uncertain, omit it from summary and add a warning "arabic||english" (both languages separated by ||).
- summary: canonical fields from the FIRST invoice page only when several different invoices are present; never mix fields between pages/invoices. Keys when applicable: documentType, seller, vatNumber, crNumber, client, clientVat, invoiceNumber, date, dueDate, subtotal, discount, taxable, taxRate, tax, deliveryFee, total, paid, remaining, currency, paymentMethod, bank, iban, account, phone, email, address, city. label = the label as printed (or the key name if none), value = exactly as printed.
- items: every priced line item of that same first invoice, name verbatim, quantity/unitPrice/amount as printed strings, raw = the full row text.
- sections: one per page image, in order, with that page's own labelled fields and remaining lines verbatim. Do not move values between pages.
- invoicePages: 1-based page numbers that are invoice pages.
- total/tax: numeric values of the first invoice only. confidence: honest 0..1.
- Check arithmetic (items sum, subtotal-discount+tax, paid+remaining vs total); on mismatch add a bilingual warning, never change a printed value.
Return JSON only matching the schema.`;

function clean(value, max = 300) {
  return typeof value === "string" ? value.slice(0, max) : value;
}
function sanitize(result) {
  const field = (f) => ({
    key: clean(f?.key ?? null, 60),
    label: clean(String(f?.label ?? ""), 120),
    value: clean(String(f?.value ?? ""), 300),
  });
  return {
    documentType: clean(result.documentType ?? null, 60),
    storeName: clean(result.storeName ?? null),
    invoiceNumber: clean(result.invoiceNumber ?? null, 120),
    dateText: clean(result.dateText ?? null, 120),
    total: typeof result.total === "number" ? result.total : null,
    tax: typeof result.tax === "number" ? result.tax : null,
    phone: clean(result.phone ?? null, 60),
    confidence: typeof result.confidence === "number"
      ? Math.min(1, Math.max(0, result.confidence)) : null,
    warnings: (result.warnings || []).slice(0, 20).map((w) => clean(String(w), 300)),
    summary: (result.summary || []).slice(0, 60).map(field).filter((f) => f.value),
    items: (result.items || []).slice(0, 200).map((i) => ({
      name: clean(String(i?.name ?? ""), 200),
      quantity: clean(i?.quantity ?? null, 60),
      unitPrice: clean(i?.unitPrice ?? null, 60),
      amount: clean(i?.amount ?? null, 60),
      raw: clean(String(i?.raw ?? i?.name ?? ""), 400),
    })).filter((i) => i.name),
    sections: (result.sections || []).slice(0, MAX_PAGES).map((s, idx) => ({
      pageNumber: Number.isInteger(s?.pageNumber) ? s.pageNumber : idx + 1,
      title: clean(s?.title ?? null, 200),
      fields: (s?.fields || []).slice(0, 80).map(field),
      lines: (s?.lines || []).slice(0, 200).map((l) => clean(String(l), 400)),
    })),
    invoicePages: (result.invoicePages || []).slice(0, MAX_PAGES)
      .filter((n) => Number.isInteger(n) && n >= 1 && n <= MAX_PAGES),
  };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/health") {
      return json({ ok: true, configured: Boolean(env.GEMINI_API_KEY) });
    }
    if (url.pathname !== "/extract" || request.method !== "POST") {
      return json({ error: "not_found" }, 404);
    }
    if (!env.GEMINI_API_KEY) return json({ error: "not_configured" }, 503);
    if (request.headers.get("x-paxdoc-client") !== "ios") {
      return json({ error: "bad_client" }, 403);
    }
    if (rateLimited(request)) return json({ error: "rate_limited" }, 429);
    const length = Number(request.headers.get("content-length") || 0);
    if (length > MAX_BODY_BYTES) return json({ error: "too_large" }, 413);

    let body;
    try { body = await request.json(); } catch { return json({ error: "bad_json" }, 400); }
    const pages = Array.isArray(body.pages) ? body.pages.slice(0, MAX_PAGES) : [];
    if (!pages.length || pages.some((p) => typeof p !== "string" || p.length > 2_500_000)) {
      return json({ error: "bad_pages" }, 400);
    }

    const model = env.GEMINI_MODEL || "gemini-flash-lite-latest";
    const parts = [{ text: PROMPT }];
    for (const page of pages) {
      parts.push({ inlineData: { mimeType: "image/jpeg", data: page } });
    }
    let response;
    try {
      response = await fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`,
        {
          method: "POST",
          headers: {
            "content-type": "application/json",
            "x-goog-api-key": env.GEMINI_API_KEY,
          },
          body: JSON.stringify({
            contents: [{ role: "user", parts }],
            generationConfig: {
              temperature: 0,
              responseMimeType: "application/json",
              responseSchema: SCHEMA,
            },
          }),
        },
      );
    } catch {
      return json({ error: "upstream_unreachable" }, 502);
    }
    if (response.status === 429) return json({ error: "quota_exceeded" }, 429);
    if (!response.ok) return json({ error: "upstream_failed", status: response.status }, 502);

    let payload;
    try { payload = await response.json(); } catch { return json({ error: "bad_upstream" }, 502); }
    const text = payload?.candidates?.[0]?.content?.parts
      ?.map((p) => p.text || "").join("") || "";
    let parsed;
    try { parsed = JSON.parse(text); } catch { return json({ error: "bad_model_json" }, 502); }
    return json(sanitize(parsed));
  },
};
