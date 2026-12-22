// Proves a student cannot read answers or solutions before submitting. TEST PROJECT ONLY.
//
// Usage (bash):
//   STUDENT_USERNAME=... STUDENT_PASSWORD='...' node scripts/test-hidden-answers.mjs
// Optional, to also check what happens after submission (and clean up after):
//   TUTOR_USERNAME=admin TUTOR_PASSWORD='...'
//
// The student must have at least one quiz opened for them.
// Reads config.js and refuses to run unless it points to a listed test project.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const TEST_PROJECT_REFS = ["wasdzigsabcpgyqjubio"];
const SECRET_FIELDS = ["correct", "answer", "steps", "tip", "methods"];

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
const { STUDENT_USERNAME, STUDENT_PASSWORD, TUTOR_USERNAME, TUTOR_PASSWORD } = process.env;
if (!STUDENT_USERNAME || !STUDENT_PASSWORD) {
  console.error("Set STUDENT_USERNAME and STUDENT_PASSWORD (a TEST student with an opened quiz).");
  process.exit(1);
}

let failures = 0;
function check(label, ok, detail) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${label}${ok ? "" : `\n      got: ${JSON.stringify(detail).slice(0, 400)}`}`);
  if (!ok) failures++;
}
async function signIn(username, password) {
  const r = await fetch(`${BASE}/auth/v1/token?grant_type=password`, {
    method: "POST", headers: { apikey: KEY, "Content-Type": "application/json" },
    body: JSON.stringify({ email: `${username}@${DOMAIN}`, password }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(`Sign-in failed for ${username}: ${j.error_description || j.msg || r.status}`);
  return { token: j.access_token, id: j.user.id };
}
async function api(token, pathAndQuery, { method = "GET", body } = {}) {
  const r = await fetch(`${BASE}/rest/v1/${pathAndQuery}`, {
    method,
    headers: { apikey: KEY, Authorization: `Bearer ${token}`, "Content-Type": "application/json", Prefer: "return=representation" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  let j = null;
  try { j = await r.json(); } catch { /* empty body */ }
  return { status: r.status, ok: r.ok, body: j };
}

let tutor = null, attemptId = null;
try {
  const student = await signIn(STUDENT_USERNAME, STUDENT_PASSWORD);
  const t = student.token;

  // ---- Before submission ----
  const qs = await api(t, "questions?select=*");
  check("student can load the questions of their opened quizzes", qs.ok && Array.isArray(qs.body) && qs.body.length > 0,
    qs.ok ? "no question visible: open a quiz for this student first" : qs);
  const rows = Array.isArray(qs.body) ? qs.body : [];
  const leaked = rows.filter((q) => SECRET_FIELDS.some((f) => f in q)).map((q) => q.id);
  check("questions contain no correct/answer/steps/tip/methods", leaked.length === 0, { leakedIds: leaked });

  for (const f of SECRET_FIELDS) {
    const r = await api(t, `questions?select=id,${f}&limit=1`);
    check(`asking questions for "${f}" is refused`, !r.ok, r);
  }

  const keys = await api(t, "question_keys?select=*");
  check("question_keys returns nothing to a student", (keys.ok && Array.isArray(keys.body) && keys.body.length === 0) || !keys.ok, keys);

  const notMine = await api(t, "rpc/attempt_solutions", { method: "POST", body: { p_attempt_id: -1 } });
  check("attempt_solutions returns nothing for an attempt that is not theirs",
    (notMine.ok && Array.isArray(notMine.body) && notMine.body.length === 0) || !notMine.ok, notMine);

  const fake = await api(t, "attempts", { method: "POST", body: {
    student_id: student.id, title: "fake", question_ids: rows.slice(0, 1).map((q) => q.id),
    answers: {}, flags: {}, score: 1, total: 1, results: {} } });
  check("student cannot insert an attempt directly (no faked scores)", !fake.ok, fake);
  if (fake.ok && fake.body?.[0]?.id) attemptId = fake.body[0].id;

  // ---- After submission (only with tutor credentials, to clean up) ----
  if (TUTOR_USERNAME && TUTOR_PASSWORD && rows.length) {
    tutor = await signIn(TUTOR_USERNAME, TUTOR_PASSWORD);
    const all = await api(tutor.token, "questions?select=id");
    const visible = new Set(rows.map((q) => q.id));
    const closed = (all.body || []).map((q) => q.id).find((id) => !visible.has(id));
    if (closed != null) {
      const sneak = await api(t, "rpc/submit_attempt", { method: "POST", body: {
        p_quiz_id: null, p_title: "test", p_question_ids: [closed], p_answers: {}, p_flags: {}, p_timed: false } });
      check("submitting a question that is not open is refused (no solutions)", !sneak.ok, sneak);
    }

    const picked = rows.slice(0, 2).map((q) => q.id);
    const sub = await api(t, "rpc/submit_attempt", { method: "POST", body: {
      p_quiz_id: null, p_title: "Hidden answers test", p_question_ids: picked, p_answers: {}, p_flags: {}, p_timed: false } });
    attemptId = sub.body?.attempt?.id ?? attemptId;
    const solIds = (sub.body?.solutions || []).map((s) => s.question_id).sort();
    check("after submission, solutions come back for exactly the attempt's questions",
      sub.ok && JSON.stringify(solIds) === JSON.stringify([...picked].sort()), sub);
    check("the database graded the attempt (blank answers score 0)", sub.ok && sub.body.attempt.score === 0, sub.body?.attempt);

    const again = await api(t, "questions?select=*");
    const leakedAfter = (again.body || []).filter((q) => SECRET_FIELDS.some((f) => f in q)).length;
    check("questions still contain no answers after submission", leakedAfter === 0, { leakedAfter });
  } else {
    console.log("SKIP  after-submission checks (set TUTOR_USERNAME and TUTOR_PASSWORD to run them)");
  }
} catch (e) {
  check("test run finished", false, String(e.message || e));
} finally {
  if (attemptId != null && tutor) {
    const d = await api(tutor.token, `attempts?id=eq.${attemptId}`, { method: "DELETE" });
    if (!d.ok) console.log(`WARNING: could not delete test attempt ${attemptId} (${d.status}).`);
  } else if (attemptId != null) {
    console.log(`NOTE: test attempt ${attemptId} was created; delete it as the tutor.`);
  }
}

console.log(failures ? `\n${failures} test(s) failed.` : "\nAll tests passed.");
process.exit(failures ? 1 : 0);
