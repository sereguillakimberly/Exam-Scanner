// Verifies PayMongo's signature and grants Pro only after checkout_session.payment.paid.
const cors = { "Access-Control-Allow-Origin": "*", "Content-Type": "application/json" };
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: cors });

function constantTimeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
function parseSignature(header: string) {
  const parts: Record<string, string> = {};
  for (const item of header.split(",")) {
    const [key, ...rest] = item.trim().split("=");
    if (key) parts[key] = rest.join("=");
  }
  return parts;
}
async function hmacHex(secret: string, value: string) {
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return [...new Uint8Array(signature)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405);
  const webhookSecret = Deno.env.get("PAYMONGO_WEBHOOK_SECRET");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  if (!webhookSecret || !serviceKey || !supabaseUrl) return reply({ error: "Webhook is not configured" }, 503);

  const rawBody = await req.text();
  const header = req.headers.get("Paymongo-Signature") ?? req.headers.get("paymongo-signature") ?? "";
  const sig = parseSignature(header);
  const timestamp = Number(sig.t);
  if (!timestamp || Math.abs(Date.now() / 1000 - timestamp) > 300) return reply({ error: "Stale or missing signature timestamp" }, 401);
  const expected = await hmacHex(webhookSecret, `${sig.t}.${rawBody}`);
  const received = sig.li || sig.te || "";
  if (!received || !constantTimeEqual(expected, received)) return reply({ error: "Invalid webhook signature" }, 401);

  let event: any;
  try { event = JSON.parse(rawBody); } catch { return reply({ error: "Invalid JSON" }, 400); }
  const eventId = event?.data?.id;
  const eventType = event?.data?.attributes?.type;
  if (!eventId || !eventType) return reply({ received: true, ignored: true });

  const headers = { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" };
  // Insert the event ID first. Duplicate webhook deliveries are acknowledged without double-crediting.
  const eventInsert = await fetch(`${supabaseUrl}/rest/v1/exam_scanner_payment_events`, {
    method: "POST", headers: { ...headers, Prefer: "return=minimal" },
    body: JSON.stringify({ event_id: eventId, event_type: eventType }),
  });
  if (eventInsert.status === 409) return reply({ received: true, duplicate: true });
  if (!eventInsert.ok) return reply({ error: "Could not record webhook event" }, 500);

  if (eventType !== "checkout_session.payment.paid") return reply({ received: true, ignored: true });
  const session = event?.data?.attributes?.data;
  const attributes = session?.attributes ?? {};
  const reference = attributes.reference_number;
  const metadata = attributes.metadata ?? {};
  const userId = metadata.user_id;
  if (!session?.id || !reference || !userId || metadata.plan !== "pro_monthly") return reply({ error: "Paid checkout is missing required order metadata" }, 400);

  const orderLookup = await fetch(`${supabaseUrl}/rest/v1/exam_scanner_payment_orders?reference_number=eq.${encodeURIComponent(reference)}&select=id,user_id,amount,status`, { headers });
  const orders = await orderLookup.json();
  const order = orders?.[0];
  if (!order || order.user_id !== userId || order.amount !== 29900) return reply({ error: "Payment order did not match" }, 400);
  if (order.status === "paid") return reply({ received: true, already_paid: true });

  const paidAt = new Date().toISOString();
  const orderUpdate = await fetch(`${supabaseUrl}/rest/v1/exam_scanner_payment_orders?id=eq.${order.id}`, {
    method: "PATCH", headers, body: JSON.stringify({ status: "paid", paid_at: paidAt }),
  });
  if (!orderUpdate.ok) return reply({ error: "Could not update paid order" }, 500);

  const billingUpdate = await fetch(`${supabaseUrl}/rest/v1/exam_scanner_billing?user_id=eq.${userId}`, {
    method: "POST",
    headers: { ...headers, Prefer: "resolution=merge-duplicates,return=minimal" },
    body: JSON.stringify({
      user_id: userId, plan: "pro", status: "active", monthly_graded_count: 0,
      period_start: paidAt,
      period_end: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString(),
      last_checkout_session_id: session.id, last_payment_at: paidAt, updated_at: paidAt,
    }),
  });
  if (!billingUpdate.ok) return reply({ error: "Payment recorded, but subscription activation failed; webhook retry required." }, 500);
  return reply({ received: true, activated: true });
});
