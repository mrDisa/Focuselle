// Test shop only. No real entitlement writes, saved cards or automatic debits.
const uuid = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i;
const paymentID = /^[a-zA-Z0-9-]{10,64}$/;
const reply = (status, data) => Response.json(data, { status, headers: { "Cache-Control": "no-store" } });
const fail = status => reply(status, {error: "checkout_unavailable"});

export function checkout({origin, publicKey, shop, key, returnURL}, send = fetch) {
  if (!/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(origin) || !publicKey ||
      !/^\d+$/.test(shop) || !/^test_[a-zA-Z0-9_-]+$/.test(key) ||
      !returnURL || new URL(returnURL).protocol !== "https:") throw Error("Missing test shop configuration");
  return async request => {
    if (request.method !== "POST") return fail(405);
    const authorization = request.headers.get("authorization");
    if (!authorization?.startsWith("Bearer ")) return fail(401);
    const body = await request.json().catch(() => null);
    if (!body || !uuid.test(body.order) || typeof body.order !== "string" ||
        Object.keys(body).some(k => !["order", "payment"].includes(k))) return fail(400);
    const create = !Object.hasOwn(body, "payment");
    if (!create && (typeof body.payment !== "string" || !paymentID.test(body.payment))) return fail(400);
    try {
      const auth = await send(origin + "/auth/v1/user", {
        headers: { authorization, apikey: publicKey }, redirect: "error", signal: AbortSignal.timeout(6000)
      });
      if (!auth.ok) return fail(401);
      const {id} = await auth.json();
      if (!uuid.test(id)) return fail(401);
      const headers = { Authorization: "Basic " + btoa(shop + ":" + key) };
      const options = {headers, redirect: "error", signal: AbortSignal.timeout(12000)};
      if (create) {
        headers["Idempotence-Key"] = body.order;
        headers["Content-Type"] = "application/json";
        options.method = "POST";
        options.body = JSON.stringify({
          amount: {value: "199.00", currency: "RUB"}, capture: true,
          confirmation: {type: "redirect", return_url: returnURL},
          description: "Focuselle Pro — тест, 1 месяц",
          metadata: {account: id, order: body.order, product: "mac_pro_test"}
        });
      }
      const result = await send("https://api.yookassa.ru/v3/payments" + (create ? "" : "/" + body.payment), options);
      if (!result.ok) return fail(502);
      const p = await result.json();
      if (p.test !== true || !paymentID.test(p.id) || (!create && p.id !== body.payment) ||
          p.amount?.value !== "199.00" || p.amount.currency !== "RUB" ||
          p.metadata?.account !== id || p.metadata.order !== body.order ||
          p.metadata.product !== "mac_pro_test") return fail(409);
      const data = { payment: p.id, status: p.status, test: true };
      if (p.status === "succeeded") {
        if (p.paid !== true) return fail(409);
        if (p.refunded_amount && p.refunded_amount.value !== "0.00") data.status = "refunded";
      } else if (p.status === "pending" && create) {
        const url = new URL(p.confirmation.confirmation_url);
        if (url.origin !== "https://yoomoney.ru" || url.username || url.password) return fail(502);
        data.url = url.href;
      } else if (!["pending","canceled"].includes(p.status)) return fail(409);
      return reply(200,data);
    } catch { return fail(502); }
  };
}
