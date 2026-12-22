// Supabase Edge Function: create-student
//
// Lets ONLY a signed-in tutor create a student account.
//
// The service role key is read from the environment: Supabase gives every
// hosted Edge Function SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY
// automatically. Never write the key's value in this repo or in the browser.
//
// Deploy (JWT is checked below, in code):
//   npx supabase functions deploy create-student --no-verify-jwt --use-api --project-ref <test project ref>
import { createClient } from "npm:@supabase/supabase-js@2";

// Must match LOGIN_DOMAIN in config.js. Override with a function secret if you change it.
const LOGIN_DOMAIN = Deno.env.get("LOGIN_DOMAIN") ?? "eleves.satmath.app";
// Same characters as slug() in app.js
const USERNAME_RE = /^[a-z0-9._-]{1,40}$/;
// Same as PW_MIN in app.js and set_student_password in SQL
const PW_MIN = 10;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function reply(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { code: "method_not_allowed", error: "Use POST." });

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) {
    return reply(500, { code: "server_misconfigured", error: "The function is missing its environment." });
  }
  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // 1. Who is calling? The browser sends the signed-in user's access token.
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "").trim();
  if (!token) return reply(401, { code: "not_signed_in", error: "Sign in first." });
  const { data: auth, error: authError } = await admin.auth.getUser(token);
  const caller = auth?.user;
  if (authError || !caller) return reply(401, { code: "not_signed_in", error: "Sign in first." });

  // 2. Is the caller the tutor?
  const { data: me, error: meError } = await admin
    .from("profiles").select("role").eq("id", caller.id).maybeSingle();
  if (meError) return reply(500, { code: "profile_lookup_failed", error: meError.message });
  if (me?.role !== "tutor") {
    return reply(403, { code: "not_tutor", error: "Only the tutor can create students." });
  }

  // 3. Check what was sent.
  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return reply(400, { code: "bad_request", error: "Send JSON: name, username, password." });
  }
  const name = typeof body.name === "string" ? body.name.trim() : "";
  const username = typeof body.username === "string" ? body.username.trim().toLowerCase() : "";
  const password = typeof body.password === "string" ? body.password : "";
  if (!name || name.length > 80) {
    return reply(400, { code: "bad_name", error: "Name is required (80 characters max)." });
  }
  if (!USERNAME_RE.test(username)) {
    return reply(400, { code: "bad_username", error: "Username: lowercase letters, digits, . _ - only." });
  }
  if (password.length < PW_MIN || password.length > 72) {
    return reply(400, { code: "bad_password", error: `Password: ${PW_MIN} to 72 characters.` });
  }

  // 4. Refuse a username that is already used.
  const { data: taken, error: takenError } = await admin
    .from("profiles").select("id").eq("username", username).maybeSingle();
  if (takenError) return reply(500, { code: "profile_lookup_failed", error: takenError.message });
  if (taken) return reply(409, { code: "username_taken", error: "This username is already taken." });

  // 5. Write a one-time ticket (only the service role can), then create the
  //    account with the same secret. The database trigger accepts a new
  //    account only with a matching ticket: public sign-up stays closed.
  const email = `${username}@${LOGIN_DOMAIN}`;
  const secret = crypto.randomUUID();
  const { error: ticketError } = await admin.from("signup_tickets").upsert(
    { email, secret, created_by: caller.id, created_at: new Date().toISOString() },
    { onConflict: "email" },
  );
  if (ticketError) return reply(500, { code: "ticket_failed", error: ticketError.message });

  const { data: created, error: createError } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { name, signup_ticket: secret },
    app_metadata: { created_by: caller.id },
  });
  if (createError || !created?.user) {
    await admin.from("signup_tickets").delete().eq("email", email);
    const msg = createError?.message ?? "Unknown error";
    if ((createError as { code?: string } | null)?.code === "email_exists" || /already|exists/i.test(msg)) {
      return reply(409, { code: "username_taken", error: "This username is already taken." });
    }
    return reply(500, { code: "create_failed", error: msg });
  }

  return reply(200, { id: created.user.id, username, name });
});
