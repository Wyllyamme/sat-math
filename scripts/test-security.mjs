// Tests for the fixes in docs/security-review.md (findings 3 to 7). TEST PROJECT ONLY.
//
// Usage (bash):
//   TUTOR_USERNAME=admin TUTOR_PASSWORD='...' node scripts/test-security.mjs
//
// Creates a throwaway student (through create-student), opens "[Test] A" for
// it, and deletes it at the end (its attempts go with it). Run
// scripts/seed-test-data.mjs first so that quiz exists.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { randomBytes } from "node:crypto";
import path from "node:path";

const TEST_PROJECT_REFS = ["wasdzigsabcpgyqjubio"];

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const conf = readFileSync(path.join(root, "config.js"), "utf8");
const pick = (k) => (conf.match(new RegExp(k + '\\s*:\\s*"([^"]+)"')) || [])[1];
const BASE = pick("SUPABASE_URL");
const KEY = pick("SUPABASE_ANON_KEY");
const DOMAIN = pick("LOGIN_DOMAIN") || "eleves.satmath.app";
const ref = (BASE || "").match(/^https:\/\/([a-z0-9]+)\.supabase\.co\/?$/)?.[1];
if (!ref || !TEST_PROJECT_REFS.includes(ref)) {
  console.error(`STOP: config.js points to "${BASE}", which is not a listed test project.`);
  process.exit(1);
}
const { TUTOR_USERNAME, TUTOR_PASSWORD } = process.env;
if (!TUTOR_USERNAME || !TUTOR_PASSWORD) {
  console.error("Set TUTOR_USERNAME and TUTOR_PASSWORD (your TEST tutor account).");
  process.exit(1);
}

let failures = 0;
function check(label, ok, detail) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${label}${ok ? "" : `\n      got: ${JSON.stringify(detail).slice(0, 300)}`}`);
  if (!ok) failures++;
}
const newPassword = () => "Sec-" + randomBytes(9).toString("base64url");   // never printed
async function auth(pathAndQuery, body, token) {
  const r = await fetch(`${BASE}/auth/v1/${pathAndQuery}`, {
    method: pathAndQuery === "user" ? "PUT" : "POST",
    headers: { apikey: KEY, "Content-Type": "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(body),
  });
  let j = {};
  try { j = await r.json(); } catch { /* empty */ }
  return { status: r.status, ok: r.ok, body: j };
}
async function signIn(username, password) {
  const r = await auth("token?grant_type=password", { email: `${username}@${DOMAIN}`, password });
  if (!r.ok) throw new Error(`Sign-in failed for ${username}: ${r.body.error_description || r.body.msg || r.status}`);
  return r.body;
}
async function api(token, pathAndQuery, { method = "GET", body } = {}) {
  const r = await fetch(`${BASE}/${pathAndQuery}`, {
    method,
    headers: { apikey: KEY, "Content-Type": "application/json", Prefer: "return=representation",
               ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  let j = null;
  try { j = await r.json(); } catch { /* empty */ }
  return { status: r.status, ok: r.ok, body: j };
}

let T, studentId;
try {
  T = (await signIn(TUTOR_USERNAME, TUTOR_PASSWORD)).access_token;
  const me = (await api(T, "rest/v1/profiles?select=id,role&role=eq.tutor")).body?.[0];

  // Throwaway student
  const username = `test-sec-${Date.now().toString(36)}`;
  let pw = newPassword();
  const made = await api(T, "functions/v1/create-student", { method: "POST", body: { name: "Security Test", username, password: pw } });
  if (!made.ok) throw new Error(`create-student: ${made.body?.error || made.status}`);
  studentId = made.body.id;
  const quiz = (await api(T, "rest/v1/quizzes?select=id,question_ids&title=eq.%5BTest%5D%20A")).body?.[0];
  if (!quiz) throw new Error('Quiz "[Test] A" not found: run scripts/seed-test-data.mjs first.');
  await api(T, "rest/v1/access", { method: "POST", body: { student_id: studentId, quiz_id: quiz.id } });
  let session = await signIn(username, pw);
  const S = session.access_token;

  // ---- Finding 3: roles cannot change through the API; first-tutor door stays closed
  let r = await api(T, `rest/v1/profiles?id=eq.${studentId}`, { method: "PATCH", body: { role: "tutor" } });
  check("tutor cannot promote a student to tutor", !r.ok, r);
  r = await api(T, `rest/v1/profiles?id=eq.${me.id}`, { method: "PATCH", body: { role: "student" } });
  check("tutor cannot demote themselves", !r.ok, r);
  r = await api(T, `rest/v1/profiles?id=eq.${studentId}`, { method: "PATCH", body: { username: "renamed" } });
  check("tutor cannot change a username", !r.ok, r);
  r = await api(T, `rest/v1/profiles?id=eq.${studentId}`, { method: "PATCH", body: { mix_enabled: false } });
  check("tutor can still change mix_enabled", r.ok && r.body?.[0]?.mix_enabled === false, r);
  r = await api(S, `rest/v1/profiles?id=eq.${studentId}`, { method: "PATCH", body: { role: "tutor" } });
  const role = (await api(T, `rest/v1/profiles?id=eq.${studentId}&select=role`)).body?.[0]?.role;
  check("student cannot change their own role", role === "student", { patch: r.status, role });
  r = await api(T, "rest/v1/settings?id=eq.1", { method: "PATCH", body: { tutor_created: false } });
  check("tutor cannot reopen the first-tutor sign-up", !r.ok, r);
  r = await auth("signup", { email: `${username}-x@${DOMAIN}`, password: newPassword(), data: { role: "tutor", name: "x" } });
  check("public sign-up asking for the tutor role is refused", !r.ok, { status: r.status });

  // ---- Finding 4: signed-out visitors cannot call tutor functions
  for (const [fn, body] of [["is_tutor", {}], ["set_student_password", { student: studentId, new_password: newPassword() }],
                            ["delete_student", { student: studentId }]]) {
    r = await api(null, `rest/v1/rpc/${fn}`, { method: "POST", body });
    check(`signed-out visitor cannot call ${fn}`, !r.ok, { status: r.status });
  }
  r = await api(null, "rest/v1/rpc/tutor_exists", { method: "POST", body: {} });
  check("tutor_exists still works for the first-launch screen", r.ok && r.body === true, r);

  // ---- Finding 5: submit_attempt limits
  const q1 = quiz.question_ids[0];
  r = await api(S, "rest/v1/rpc/submit_attempt", { method: "POST", body: {
    p_quiz_id: null, p_title: "big", p_question_ids: [q1], p_answers: { [q1]: "x".repeat(40000) }, p_flags: {}, p_timed: false } });
  check("answers over 32 kB are refused", !r.ok, { status: r.status, msg: r.body?.message });
  r = await api(S, "rest/v1/rpc/submit_attempt", { method: "POST", body: {
    p_quiz_id: null, p_title: "extra", p_question_ids: [q1], p_answers: { [q1]: "1", "999999": "junk" }, p_flags: { "999999": true }, p_timed: false } });
  check("answers and flags for other questions are dropped",
    r.ok && JSON.stringify(Object.keys(r.body.attempt.answers)) === JSON.stringify([String(q1)]) && Object.keys(r.body.attempt.flags).length === 0,
    r.body?.attempt ?? r.body);
  let refusedAt = null;
  for (let i = 2; i <= 21 && refusedAt === null; i++) {
    r = await api(S, "rest/v1/rpc/submit_attempt", { method: "POST", body: {
      p_quiz_id: null, p_title: "burst", p_question_ids: [q1], p_answers: {}, p_flags: {}, p_timed: false } });
    if (!r.ok) refusedAt = i;
  }
  check("the 21st attempt within 10 minutes is refused", refusedAt === 21, { refusedAt, msg: r.body?.message });

  // ---- Finding 6: a password reset signs the student out
  pw = newPassword();
  r = await api(T, "rest/v1/rpc/set_student_password", { method: "POST", body: { student: studentId, new_password: pw } });
  check("tutor can reset the password", r.ok, r);
  r = await auth("token?grant_type=refresh_token", { refresh_token: session.refresh_token });
  check("the old refresh token no longer works after the reset", !r.ok, { status: r.status });
  session = await signIn(username, pw);
  check("the new password signs in", !!session.access_token, null);
  r = await api(T, "rest/v1/rpc/set_student_password", { method: "POST", body: { student: studentId, new_password: "short-9ch" } });
  check("a reset shorter than 10 characters is refused", !r.ok, { status: r.status });

  // ---- Finding 7: Supabase's own minimum password length is 10
  r = await auth("user", { password: "short-9ch" }, session.access_token);
  check("Supabase refuses a 9-character password change", !r.ok, { status: r.status, code: r.body?.error_code });
} catch (e) {
  check("test run finished", false, String(e.message || e));
} finally {
  if (T && studentId) {
    const d = await api(T, "rest/v1/rpc/delete_student", { method: "POST", body: { student: studentId } });
    if (!d.ok) console.log(`WARNING: could not delete the throwaway student (${d.status}).`);
  }
}

console.log(failures ? `\n${failures} test(s) failed.` : "\nAll tests passed.");
process.exit(failures ? 1 : 0);
