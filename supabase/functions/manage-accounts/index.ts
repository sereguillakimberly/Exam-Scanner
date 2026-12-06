// Owner/admin account management. Teachers cannot call this endpoint.
const cors = {
  "Access-Control-Allow-Origin": "https://sereguillakimberly.github.io",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const OWNER_EMAIL = "sereguillakimberly98@gmail.com";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceKey) return json({ error: "Account management is not configured on the server." }, 503);

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "Sign in first." }, 401);
  const authResponse = await fetch(`${supabaseUrl}/auth/v1/user`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${token}` },
  });
  if (!authResponse.ok) return json({ error: "Your session expired. Please sign in again." }, 401);
  const caller = await authResponse.json();
  const headers = { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" };

  const callerProfileResponse = await fetch(
    `${supabaseUrl}/rest/v1/exam_scanner_profiles?id=eq.${encodeURIComponent(caller.id)}&select=role,email`,
    { headers },
  );
  if (!callerProfileResponse.ok) return json({ error: "Could not verify your account role. Apply supabase/accounts.sql first." }, 500);
  const callerProfiles = await callerProfileResponse.json();
  const callerRole = callerProfiles?.[0]?.role;
  const isOwner = String(caller.email ?? "").toLowerCase() === OWNER_EMAIL;
  if (!isOwner && callerRole !== "admin") return json({ error: "Administrator permission is required." }, 403);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "Invalid request body." }, 400); }
  const action = body?.action;

  if (action === "billing_summary") {
    const summaryResponse = await fetch(`${supabaseUrl}/rest/v1/rpc/get_exam_scanner_admin_billing_summary`, {
      method: "POST",
      headers,
      body: JSON.stringify({ p_admin_user_id: caller.id }),
    });
    if (!summaryResponse.ok) return json({ error: "Could not load billing summary. Apply supabase/phase9.sql after the billing and accounts migrations." }, 500);
    return json(await summaryResponse.json());
  }

  if (action === "list") {
    const response = await fetch(
      `${supabaseUrl}/rest/v1/exam_scanner_profiles?select=id,email,full_name,role,created_at&order=created_at.asc`,
      { headers },
    );
    if (!response.ok) return json({ error: "Could not load account list." }, 500);
    return json({ accounts: await response.json(), is_owner: isOwner });
  }

  if (action === "invite") {
    const email = String(body.email ?? "").trim().toLowerCase();
    const fullName = String(body.full_name ?? "").trim().slice(0, 80);
    const requestedRole = body.role === "admin" ? "admin" : "teacher";
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return json({ error: "Enter a valid email address." }, 400);
    if (!fullName) return json({ error: "Enter the teacher's or administrator's full name." }, 400);
    if (email === OWNER_EMAIL) return json({ error: "The owner account is already the primary administrator." }, 409);
    if (requestedRole === "admin" && !isOwner) return json({ error: "Only the owner can invite another administrator." }, 403);

    const redirect = "https://sereguillakimberly.github.io/Exam-Scanner/";
    const inviteResponse = await fetch(`${supabaseUrl}/auth/v1/invite?redirect_to=${encodeURIComponent(redirect)}`, {
      method: "POST",
      headers,
      body: JSON.stringify({ email, data: { full_name: fullName } }),
    });
    const inviteResult = await inviteResponse.json();
    if (!inviteResponse.ok) {
      const detail = inviteResult?.msg ?? inviteResult?.message ?? inviteResult?.error_description ?? "Invitation could not be sent.";
      return json({ error: detail }, inviteResponse.status === 422 ? 409 : 502);
    }
    const invitedUserId = inviteResult?.id;
    if (!invitedUserId) return json({ error: "Invitation was sent, but the account profile could not be confirmed. Refresh the account list." }, 502);

    if (requestedRole === "admin") {
      const roleResponse = await fetch(`${supabaseUrl}/rest/v1/exam_scanner_profiles?id=eq.${encodeURIComponent(invitedUserId)}`, {
        method: "PATCH",
        headers: { ...headers, Prefer: "return=minimal" },
        body: JSON.stringify({ role: "admin", full_name: fullName, email }),
      });
      if (!roleResponse.ok) return json({ error: "Invitation was sent, but administrator role assignment failed. Contact the owner." }, 500);
    } else {
      await fetch(`${supabaseUrl}/rest/v1/exam_scanner_profiles?id=eq.${encodeURIComponent(invitedUserId)}`, {
        method: "PATCH",
        headers: { ...headers, Prefer: "return=minimal" },
        body: JSON.stringify({ full_name: fullName, email }),
      });
    }
    return json({ invited: true, email, role: requestedRole });
  }

  if (action === "set_role") {
    const targetId = String(body.user_id ?? "");
    const role = body.role === "admin" ? "admin" : body.role === "teacher" ? "teacher" : "";
    if (!targetId || !role) return json({ error: "Choose a valid account and role." }, 400);
    if (targetId === caller.id) return json({ error: "You cannot change your own administrator role." }, 403);
    const targetResponse = await fetch(
      `${supabaseUrl}/rest/v1/exam_scanner_profiles?id=eq.${encodeURIComponent(targetId)}&select=id,email,role`,
      { headers },
    );
    if (!targetResponse.ok) return json({ error: "Could not verify the selected account." }, 500);
    const targets = await targetResponse.json();
    const target = targets?.[0];
    if (!target) return json({ error: "Account not found." }, 404);
    if (String(target.email ?? "").toLowerCase() === OWNER_EMAIL) return json({ error: "The owner administrator role is protected." }, 403);
    if (!isOwner && (target.role === "admin" || role === "admin")) return json({ error: "Only the owner can change administrator roles." }, 403);

    const update = await fetch(`${supabaseUrl}/rest/v1/exam_scanner_profiles?id=eq.${encodeURIComponent(targetId)}`, {
      method: "PATCH",
      headers: { ...headers, Prefer: "return=minimal" },
      body: JSON.stringify({ role, updated_at: new Date().toISOString() }),
    });
    if (!update.ok) return json({ error: "Could not update the account role." }, 500);
    return json({ updated: true, role });
  }

  return json({ error: "Unknown account management action." }, 400);
});
