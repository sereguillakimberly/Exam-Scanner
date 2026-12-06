// Verifies PayMongo's signature and atomically activates Pro only for paid checkout sessions.
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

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
  const sig = parseSignature(req.headers.get("Paymongo-Signature") ?? req.headers.get("paymongo-signature") ?? "");
  const timestamp = Number(sig.t);
  if (!timestamp || Math.abs(Date.now() / 1000 - timestamp) > 300) return reply({ error: "Stale or missing signature timestamp" }, 401);
  const expected = await hmacHex(webhookSecret, `${sig.t}.${rawBody}`);
  let event: any;
  try { event = JSON.parse(rawBody); } catch { return reply({ error: "Invalid JSON" }, 400); }
  const received = event?.data?.attributes?.livemode ? sig.li : sig.te;
  if (!received || !constantTimeEqual(expected, received)) return reply({ error: "Invalid webhook signature" }, 401);

  const eventId = event?.data?.id;
  const eventType = event?.data?.attributes?.type;
  if (!eventId || !eventType) return reply({ received: true, ignored: true });
  if (eventType !== "checkout_session.payment.paid") return reply({ received: true, ignored: true });

  const session = event?.data?.attributes?.data;
  const attributes = session?.attributes ?? {};
  const reference = attributes.reference_number;
  const metadata = attributes.metadata ?? {};
  const userId = metadata.user_id;
  const amountPaid = Number(attributes.amount_total ?? attributes.amount_paid);
  if (!session?.id || !reference || !userId || metadata.plan !== "pro_monthly" || amountPaid !== 29900 || attributes.currency !== "PHP") {
    return reply({ error: "Paid checkout details did not match the expected Pro order" }, 400);
  }

  const rpc = await fetch(`${supabaseUrl}/rest/v1/rpc/activate_exam_scanner_pro_from_webhook`, {
    method: "POST",
    headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      p_event_id: eventId,
      p_event_type: eventType,
      p_reference_number: reference,
      p_checkout_session_id: session.id,
      p_user_id: userId,
    }),
  });
  const result = await rpc.json();
  if (!rpc.ok) return reply({ error: "Could not activate the subscription; PayMongo should retry this event." }, 500);
  return reply({ received: true, ...result });
});
