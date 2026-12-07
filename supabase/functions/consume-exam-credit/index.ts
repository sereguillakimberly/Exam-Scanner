// Authenticated endpoint: consumes monthly allowance or prepaid credits atomically.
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
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\\s+/i, "");
  if (!token) return json({ error: "Sign in to use your grading allowance." }, 401);
  const userResponse = await fetch(`${supabaseUrl}/auth/v1/user`, { headers: { apikey: anonKey, Authorization: `Bearer ${token}` } });
  if (!userResponse.ok) return json({ error: "Your session expired. Please sign in again." }, 401);
  const user = await userResponse.json();
  const email = String(user.email ?? "").toLowerCase();
  if (["sereguillakimberly98@gmail.com", "sereguillak@gmail.com"].includes(email)) {
    return json({ allowed: true, is_owner: true, plan: "pro", used: 0, limit: null, period_end: null, billing_source: "owner" });
  }
  let body: { prefer_prepaid?: boolean } = {};
  try { body = await req.json(); } catch { body = {}; }
  const rpc = await fetch(`${supabaseUrl}/rest/v1/rpc/consume_exam_scanner_credit`, {
    method: "POST",
    headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({ p_user_id: user.id, p_prefer_prepaid: body.prefer_prepaid === true }),
  });
  const result = await rpc.json();
  if (!rpc.ok) return json({ error: "Could not verify your plan allowance. Please try again." }, 500);
  return json(result);
});
