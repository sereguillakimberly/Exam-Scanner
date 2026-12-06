// Creates a one-time PayMongo Hosted Checkout session for one month of Pro.
const cors = {
  "Access-Control-Allow-Origin": "https://sereguillakimberly.github.io",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const paymongoSecret = Deno.env.get("PAYMONGO_SECRET_KEY");
  if (!paymongoSecret) return json({ error: "Payments are not configured yet. The owner must add the PayMongo test or live secret key." }, 503);

  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "Please sign in before upgrading." }, 401);

  const userResponse = await fetch(`${supabaseUrl}/auth/v1/user`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${token}` },
  });
  if (!userResponse.ok) return json({ error: "Your session is invalid. Please sign in again." }, 401);
  const user = await userResponse.json();
  if (String(user.email ?? "").toLowerCase() === "sereguillakimberly98@gmail.com") {
    return json({ error: "The owner account has complimentary lifetime access and does not need a subscription." }, 403);
  }

  const orderId = crypto.randomUUID();
  const reference = `EXAMPRO-${orderId.replaceAll("-", "").slice(0, 18).toUpperCase()}`;
  const restHeaders = { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" };
  const orderInsert = await fetch(`${supabaseUrl}/rest/v1/exam_scanner_payment_orders`, {
    method: "POST",
    headers: { ...restHeaders, Prefer: "return=representation" },
    body: JSON.stringify({ id: orderId, user_id: user.id, reference_number: reference, amount: 29900, currency: "PHP", status: "pending" }),
  });
  if (!orderInsert.ok) return json({ error: "Could not create your payment order. Please try again." }, 500);

  const origin = "https://sereguillakimberly.github.io/Exam-Scanner/";
  const checkoutResponse = await fetch("https://api.paymongo.com/v2/checkout_sessions", {
    method: "POST",
    headers: {
      Authorization: `Basic ${btoa(paymongoSecret + ":")}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      data: { attributes: {
        line_items: [{ name: "Exam Scanner Pro Teacher — 1 month", amount: 29900, currency: "PHP", quantity: 1 }],
        payment_method_types: ["gcash"],
        description: "Exam Scanner Pro Teacher monthly plan",
        reference_number: reference,
        success_url: origin + "?payment=return",
        cancel_url: origin + "?payment=cancelled",
        send_email_receipt: true,
        metadata: { user_id: user.id, order_id: orderId, plan: "pro_monthly" },
      } },
    }),
  });
  const checkout = await checkoutResponse.json();
  if (!checkoutResponse.ok) {
    await fetch(`${supabaseUrl}/rest/v1/exam_scanner_payment_orders?id=eq.${orderId}`, {
      method: "PATCH", headers: restHeaders, body: JSON.stringify({ status: "failed" }),
    });
    return json({ error: checkout?.errors?.[0]?.detail ?? "PayMongo could not create checkout. Check the server configuration." }, 502);
  }

  const session = checkout?.data;
  const checkoutUrl = session?.attributes?.checkout_url;
  const sessionId = session?.id;
  if (!checkoutUrl || !sessionId) return json({ error: "PayMongo returned an incomplete checkout response." }, 502);

  const updateOrder = await fetch(`${supabaseUrl}/rest/v1/exam_scanner_payment_orders?id=eq.${orderId}`, {
    method: "PATCH", headers: restHeaders, body: JSON.stringify({ checkout_session_id: sessionId }),
  });
  if (!updateOrder.ok) return json({ error: "Checkout was created but the order could not be updated. Contact support before retrying." }, 500);
  return json({ checkout_url: checkoutUrl });
});
