// Tests for supabase/setup/09_multi_tutor.sql: two tutors, each with their own
// students. TEST PROJECT ONLY.
//
// Needs two TEST tutor accounts (make the second one with
// supabase/extras/make_tutor.sql):
//   TUTOR_USERNAME=... TUTOR_PASSWORD=... TUTOR2_USERNAME=... TUTOR2_PASSWORD=... \
//     node scripts/test-multi-tutor.mjs
//
// Each tutor creates a throwaway student (through create-student); quiz
// "[Test] A" is opened for both. Both students are deleted at the end.
// Run scripts/seed-test-data.mjs first so that quiz exists.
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
const { TUTOR_USERNAME, TUTOR_PASSWORD, TUTOR2_USERNAME, TUTOR2_PASSWORD } = process.env;
if (!TUTOR_USERNAME || !TUTOR_PASSWORD || !TUTOR2_USERNAME || !TUTOR2_PASSWORD) {
  console.error("Set TUTOR_USERNAME, TUTOR_PASSWORD, TUTOR2_USERNAME and TUTOR2_PASSWORD (two TEST tutors).");
  process.exit(1);
}

let failures = 0;
function check(label, ok, detail) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${label}${ok ? "" : `\n      got: ${JSON.stringify(detail).slice(0, 300)}`}`);
  if (!ok) failures++;
}
const newPassword = () => "Mt-" + randomBytes(9).toString("base64url");   // never printed
async function signIn(username, password) {
  const r = await fetch(`${BASE}/auth/v1/token?grant_type=password`, {
    method: "POST", headers: { apikey: KEY, "Content-Type": "application/json" },
    body: JSON.stringify({ email: `${username}@${DOMAIN}`, password }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`Sign-in failed for ${username}: ${j.error_description || j.msg || r.status}`);
  return j;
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

const made = [];   // [token, studentId] to delete at the end
try {
  const A = await signIn(TUTOR_USERNAME, TUTOR_PASSWORD), B = await signIn(TUTOR2_USERNAME, TUTOR2_PASSWORD);
  const TA = A.access_token, TB = B.access_token;
  for (const [t, u] of [[TA, A.user.id], [TB, B.user.id]]) {
    const me = (await api(t, `rest/v1/profiles?select=role&id=eq.${u}`)).body?.[0];
    if (me?.role !== "tutor") throw new Error("Both accounts must be tutors (supabase/extras/make_tutor.sql).");
  }
  const quiz = (await api(TA, "rest/v1/quizzes?select=id,question_ids&title=eq.%5BTest%5D%20A")).body?.[0];
  if (!quiz) throw new Error('Quiz "[Test] A" not found: run scripts/seed-test-data.mjs first.');

  // Each tutor creates a student
  const stamp = Date.now().toString(36);
  const pwA = newPassword(), pwB = newPassword();
  const sa = await api(TA, "functions/v1/create-student", { method: "POST", body: { name: "Student of A", username: `mt-a-${stamp}`, password: pwA } });
  const sb = await api(TB, "functions/v1/create-student", { method: "POST", body: { name: "Student of B", username: `mt-b-${stamp}`, password: pwB } });
  if (!sa.ok || !sb.ok) throw new Error(`create-student: ${sa.body?.error || sa.status} / ${sb.body?.error || sb.status}`);
  const SA = sa.body.id, SB = sb.body.id;
  made.push([TA, SA], [TB, SB]);

  // Ownership recorded
  let r = await api(TA, `rest/v1/profiles?select=tutor_id&id=eq.${SA}`);
  check("a new student belongs to the tutor who created it", r.body?.[0]?.tutor_id === A.user.id, r.body);

  // Each tutor sees only their own students
  r = await api(TA, "rest/v1/profiles?select=id,role");
  const seenA = new Set((r.body || []).map((p) => p.id));
  check("tutor A sees their own student", seenA.has(SA), r.body);
  check("tutor A does not see tutor B's student", !seenA.has(SB), r.body);
  check("tutor A does not see tutor B's profile", !seenA.has(B.user.id), r.body);
  r = await api(TB, `rest/v1/profiles?select=id&id=eq.${SA}`);
  check("tutor B cannot read tutor A's student", Array.isArray(r.body) && r.body.length === 0, r.body);

  // Opening quizzes
  r = await api(TA, "rest/v1/access", { method: "POST", body: { student_id: SA, quiz_id: quiz.id } });
  check("tutor A can open a quiz for their own student", r.ok, r);
  r = await api(TA, "rest/v1/access", { method: "POST", body: { student_id: SB, quiz_id: quiz.id } });
  check("tutor A cannot open a quiz for tutor B's student", !r.ok, r);
  r = await api(TB, "rest/v1/access", { method: "POST", body: { student_id: SB, quiz_id: quiz.id } });
  check("tutor B can open a quiz for their own student", r.ok, r);
  r = await api(TA, `rest/v1/access?select=student_id&student_id=eq.${SB}`);
  check("tutor A cannot see tutor B's student's opened quizzes", Array.isArray(r.body) && r.body.length === 0, r.body);

  // Results and solutions
  const sessB = await signIn(`mt-b-${stamp}`, pwB);
  const q1 = quiz.question_ids[0];
  r = await api(sessB.access_token, "rest/v1/rpc/submit_attempt", { method: "POST", body: {
    p_quiz_id: quiz.id, p_title: "mt", p_question_ids: [q1], p_answers: { [q1]: "1" }, p_flags: {}, p_timed: false } });
  check("tutor B's student can submit an attempt", r.ok, r);
  const attB = r.body?.attempt?.id;
  r = await api(TA, `rest/v1/attempts?select=id&student_id=eq.${SB}`);
  check("tutor A cannot see tutor B's student's results", Array.isArray(r.body) && r.body.length === 0, r.body);
  r = await api(TB, `rest/v1/attempts?select=id&id=eq.${attB}`);
  check("tutor B sees their student's result", r.body?.length === 1, r.body);
  r = await api(TA, "rest/v1/rpc/attempt_solutions", { method: "POST", body: { p_attempt_id: attB } });
  check("tutor A gets no solutions for tutor B's student's attempt", r.ok && Array.isArray(r.body) && r.body.length === 0, r.body);
  r = await api(TB, "rest/v1/rpc/attempt_solutions", { method: "POST", body: { p_attempt_id: attB } });
  check("tutor B gets the solutions for their student's attempt", r.ok && r.body?.length === 1, r.body);
  r = await api(TA, `rest/v1/attempts?id=eq.${attB}`, { method: "DELETE" });
  const still = await api(TB, `rest/v1/attempts?select=id&id=eq.${attB}`);
  check("tutor A cannot delete tutor B's student's attempt", still.body?.length === 1, { del: r.status, still: still.body });

  // Changing, resetting, deleting
  r = await api(TA, `rest/v1/profiles?id=eq.${SB}`, { method: "PATCH", body: { name: "Changed by A" } });
  check("tutor A cannot change tutor B's student", Array.isArray(r.body) && r.body.length === 0, r);
  r = await api(TA, `rest/v1/profiles?id=eq.${SA}`, { method: "PATCH", body: { tutor_id: B.user.id } });
  check("a tutor cannot hand a student to another tutor through the API", !r.ok, r);
  r = await api(TA, "rest/v1/rpc/set_student_password", { method: "POST", body: { student: SB, new_password: newPassword() } });
  check("tutor A cannot reset tutor B's student's password", !r.ok, r);
  r = await api(TA, "rest/v1/rpc/delete_student", { method: "POST", body: { student: SB } });
  const alive = await api(TB, `rest/v1/profiles?select=id&id=eq.${SB}`);
  check("tutor A cannot delete tutor B's student", !r.ok && alive.body?.length === 1, { del: r.status, alive: alive.body });
  r = await api(TA, "rest/v1/rpc/set_student_password", { method: "POST", body: { student: SA, new_password: newPassword() } });
  check("tutor A can reset their own student's password", r.ok, r);

  // Shared bank
  r = await api(TB, `rest/v1/question_keys?select=question_id&question_id=eq.${q1}`);
  check("both tutors share the answer keys", r.body?.length === 1, r.body);
  r = await api(TB, `rest/v1/quizzes?select=id&id=eq.${quiz.id}`);
  check("both tutors share the quizzes", r.body?.length === 1, r.body);

  // Each student sees their own tutor's name, and only that
  const tutorNameB = (await api(TB, `rest/v1/profiles?select=name&id=eq.${B.user.id}`)).body?.[0]?.name;
  r = await api(sessB.access_token, "rest/v1/rpc/my_tutor_name", { method: "POST", body: {} });
  check("tutor B's student sees tutor B's name", r.ok && r.body === tutorNameB, { got: r.body });
  r = await api(TA, "rest/v1/rpc/my_tutor_name", { method: "POST", body: {} });
  check("a tutor gets no tutor name", r.ok && r.body === null, r.body);
  r = await api(sessB.access_token, `rest/v1/profiles?select=name&id=eq.${B.user.id}`);
  check("the student still cannot read their tutor's profile", Array.isArray(r.body) && r.body.length === 0, r.body);

  // Students still see only themselves
  r = await api(sessB.access_token, "rest/v1/profiles?select=id");
  check("a student sees only their own profile", r.body?.length === 1 && r.body[0].id === SB, r.body);
} catch (e) {
  check("test run finished", false, String(e.message || e));
} finally {
  for (const [t, id] of made) {
    const d = await api(t, "rest/v1/rpc/delete_student", { method: "POST", body: { student: id } });
    if (!d.ok) console.log(`WARNING: could not delete a throwaway student (${d.status}).`);
  }
}

console.log(failures ? `\n${failures} test(s) failed.` : "\nAll tests passed.");
process.exit(failures ? 1 : 0);
