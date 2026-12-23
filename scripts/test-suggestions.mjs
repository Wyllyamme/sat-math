// Tests for supabase/setup/10_suggestions.sql: mastery per skill, time per
// question, the tutor's suggestion controls and the suggestions log.
// TEST PROJECT ONLY.
//
//   TUTOR_USERNAME=... TUTOR_PASSWORD=... TUTOR2_USERNAME=... TUTOR2_PASSWORD=... \
//     node scripts/test-suggestions.mjs
//
// Needs two TEST tutors (supabase/extras/make_tutor.sql) and the seed
// (scripts/seed-test-data.mjs: quizzes "[Test] A" and "[Test] B"). Tutor A
// creates two throwaway students, tutor B one; all three are deleted at the end.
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
const newPassword = () => "Sg-" + randomBytes(9).toString("base64url");   // never printed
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
const rpc = (t, fn, body) => api(t, `rest/v1/rpc/${fn}`, { method: "POST", body });

// Same formula as refresh_skill_stats() in 10_suggestions.sql (one attempt per skill here).
function expectedMastery(answers, prior) {
  // answers: [{ok, difficulty}], most recent first
  let num = 0, den = 0;
  answers.forEach((a, rk) => {
    const w = Math.pow(0.9, rk) * (a.difficulty === "Hard" ? 2 : a.difficulty === "Medium" ? 1.5 : 1);
    num += w * (a.ok ? 1 : 0); den += w;
  });
  return Math.round(((num + 3 * prior) / (den + 3)) * 1000) / 1000;
}

const made = [];
try {
  const A = await signIn(TUTOR_USERNAME, TUTOR_PASSWORD), B = await signIn(TUTOR2_USERNAME, TUTOR2_PASSWORD);
  const TA = A.access_token, TB = B.access_token;
  const quizzes = (await api(TA, "rest/v1/quizzes?select=id,title,question_ids&title=in.(%22%5BTest%5D%20A%22,%22%5BTest%5D%20B%22)")).body || [];
  const QA = quizzes.find((q) => q.title === "[Test] A"), QB = quizzes.find((q) => q.title === "[Test] B");
  if (!QA || !QB) throw new Error('Quizzes "[Test] A" / "[Test] B" not found: run scripts/seed-test-data.mjs first.');
  const allIds = [...QA.question_ids, ...QB.question_ids];
  const qs = (await api(TA, `rest/v1/questions?select=id,skill,difficulty&id=in.(${allIds.join(",")})`)).body || [];
  const Q = new Map(qs.map((q) => [q.id, q]));

  const stamp = Date.now().toString(36);
  const mkStudent = async (t, tag) => {
    const pw = newPassword(), username = `sg-${tag}-${stamp}`;
    const r = await api(t, "functions/v1/create-student", { method: "POST", body: { name: `Sugg ${tag}`, username, password: pw } });
    if (!r.ok) throw new Error(`create-student: ${r.body?.error || r.status}`);
    made.push([t, r.body.id]);
    return { id: r.body.id, username, pw };
  };
  const S1 = await mkStudent(TA, "a1"), S2 = await mkStudent(TA, "a2"), S3 = await mkStudent(TB, "b1");
  for (const [t, s] of [[TA, S1], [TA, S2], [TB, S3]]) {
    for (const q of [QA, QB]) await api(t, "rest/v1/access", { method: "POST", body: { student_id: s.id, quiz_id: q.id } });
  }
  const T1 = (await signIn(S1.username, S1.pw)).access_token;
  const T2 = (await signIn(S2.username, S2.pw)).access_token;

  // --- new profile columns
  let r = await api(TA, `rest/v1/profiles?select=suggest_on,suggest_skill&id=eq.${S1.id}`);
  check("a new student has suggestions on and no pinned skill", r.body?.[0]?.suggest_on === true && r.body[0].suggest_skill === null, r.body);

  // --- mastery is computed when an attempt is saved
  const ids = QA.question_ids;
  const answers = { [ids[0]]: 0, [ids[1]]: "999999" };   // the third is left blank
  r = await rpc(T1, "submit_attempt", { p_quiz_id: QA.id, p_title: "sg", p_question_ids: ids, p_answers: answers, p_flags: {}, p_timed: false });
  check("student 1 submits an attempt", r.ok, r);
  const att = r.body?.attempt;
  r = await api(T1, `rest/v1/skill_stats?select=*&student_id=eq.${S1.id}`);
  const st = r.body || [];
  const skillA = Q.get(ids[0])?.skill;
  const row = st.find((x) => x.skill === skillA);
  check("skill_stats has a row for the attempt's skill", !!row, st);
  if (row && att) {
    const res = ids.map((id) => ({ ok: !!att.results[id], difficulty: Q.get(id).difficulty }));
    const right = res.filter((x) => x.ok).length;
    check("answered and correct match the attempt", row.answered === ids.length && row.correct === right, row);
    // one attempt, one skill: the database ranks its answers in question order
    const exp = expectedMastery(res, right / ids.length);
    check("mastery follows the documented formula", Math.abs(Number(row.mastery) - exp) < 0.0015, { db: row.mastery, expected: exp });
    check("no time known yet", row.avg_seconds === null, row);
  }

  // --- time per question
  const times = { [ids[0]]: 12, [ids[1]]: 30.4, [ids[2]]: -5, 999999999: 40, junk: "x" };
  r = await rpc(T2, "save_attempt_times", { p_attempt_id: att?.id, p_times: { [ids[0]]: 1 } });
  check("another student cannot save times on student 1's attempt", r.ok && r.body === false, r);
  r = await rpc(T1, "save_attempt_times", { p_attempt_id: att?.id, p_times: times });
  check("student 1 saves the times of their own attempt", r.ok && r.body === true, r);
  r = await rpc(T1, "save_attempt_times", { p_attempt_id: att?.id, p_times: { [ids[0]]: 99 } });
  check("times can be saved only once", r.ok && r.body === false, r);
  r = await api(TA, `rest/v1/attempts?select=times&id=eq.${att?.id}`);
  const saved = r.body?.[0]?.times || {};
  check("only valid times of the attempt's questions are kept",
        saved[ids[0]] === 12 && saved[ids[1]] === 30 && !(ids[2] in saved) && Object.keys(saved).length === 2, saved);
  r = await api(T1, `rest/v1/skill_stats?select=avg_seconds&student_id=eq.${S1.id}&skill=eq.${skillA}`);
  check("the average time is recalculated", Number(r.body?.[0]?.avg_seconds) === 21, r.body);

  // --- who can read the stats
  r = await api(T2, `rest/v1/skill_stats?select=skill&student_id=eq.${S1.id}`);
  check("another student cannot read student 1's mastery", Array.isArray(r.body) && r.body.length === 0, r.body);
  r = await api(TA, `rest/v1/skill_stats?select=skill&student_id=eq.${S1.id}`);
  check("student 1's tutor reads their mastery", r.body?.length >= 1, r.body);
  r = await api(TB, `rest/v1/skill_stats?select=skill&student_id=eq.${S1.id}`);
  check("another tutor cannot read student 1's mastery", Array.isArray(r.body) && r.body.length === 0, r.body);

  // --- nobody writes the stats directly
  r = await api(T1, "rest/v1/skill_stats", { method: "POST", body: { student_id: S1.id, skill: "pct", answered: 9, correct: 9, mastery: 1, last_at: new Date().toISOString() } });
  check("a student cannot add mastery rows", !r.ok, r);
  r = await api(T1, `rest/v1/skill_stats?student_id=eq.${S1.id}`, { method: "PATCH", body: { mastery: 1 } });
  check("a student cannot change their mastery", !r.ok || (Array.isArray(r.body) && r.body.length === 0), r);
  r = await api(TA, `rest/v1/skill_stats?student_id=eq.${S1.id}`, { method: "DELETE" });
  const still = await api(TA, `rest/v1/skill_stats?select=skill&student_id=eq.${S1.id}`);
  check("a tutor cannot delete mastery rows", still.body?.length >= 1, { del: r.status, still: still.body });
  r = await rpc(T1, "refresh_skill_stats", { p_student: S1.id });
  check("nobody can call refresh_skill_stats through the API", !r.ok, r);

  // --- the suggestions log
  r = await rpc(T1, "log_suggestion", { p_skill: skillA, p_source: "auto" });
  const sid = r.body;
  check("a student logs the suggestion they were shown", r.ok && Number.isInteger(sid), r);
  r = await rpc(T1, "log_suggestion", { p_skill: skillA, p_source: "auto" });
  check("the same skill on the same day gives the same row", r.ok && r.body === sid, r);
  r = await rpc(T1, "log_suggestion", { p_skill: "no-such-skill", p_source: "auto" });
  check("an unknown skill is refused", !r.ok, r);
  r = await rpc(TA, "log_suggestion", { p_skill: skillA, p_source: "auto" });
  check("a tutor cannot log suggestions", !r.ok, r);
  await rpc(T2, "suggestion_event", { p_id: sid, p_event: "dismissed" });
  await rpc(T1, "suggestion_event", { p_id: sid, p_event: "started" });
  await rpc(T1, "suggestion_event", { p_id: sid, p_event: "submitted", p_attempt_id: att?.id });
  r = await api(TA, `rest/v1/suggestions?select=*&id=eq.${sid}`);
  const log = r.body?.[0];
  check("the tutor sees the log: started, linked to the attempt, not dismissed by someone else",
        !!log && !!log.started_at && log.attempt_id === att?.id && log.dismissed_at === null, log);
  r = await api(TB, `rest/v1/suggestions?select=id&id=eq.${sid}`);
  check("another tutor cannot see the log", Array.isArray(r.body) && r.body.length === 0, r.body);
  r = await api(T1, "rest/v1/suggestions", { method: "POST", body: { student_id: S1.id, skill: skillA, source: "auto" } });
  check("a student cannot write the log directly", !r.ok, r);

  // --- the tutor's controls
  r = await api(TA, `rest/v1/profiles?id=eq.${S1.id}`, { method: "PATCH", body: { suggest_on: false, suggest_skill: "nleq" } });
  check("the tutor turns suggestions off and pins a skill", r.ok && r.body?.[0]?.suggest_on === false && r.body[0].suggest_skill === "nleq", r);
  r = await api(TB, `rest/v1/profiles?id=eq.${S1.id}`, { method: "PATCH", body: { suggest_on: true } });
  check("another tutor cannot change them", Array.isArray(r.body) && r.body.length === 0, r);
  r = await api(T1, `rest/v1/profiles?id=eq.${S1.id}`, { method: "PATCH", body: { suggest_on: true, suggest_skill: null } });
  const prof = (await api(TA, `rest/v1/profiles?select=suggest_on,suggest_skill&id=eq.${S1.id}`)).body?.[0];
  check("the student cannot change them", prof?.suggest_on === false && prof?.suggest_skill === "nleq", { patch: r.status, prof });

  // --- deleting an attempt recalculates; deleting a student still works
  r = await api(TA, `rest/v1/attempts?id=eq.${att?.id}`, { method: "DELETE" });
  const after = await api(TA, `rest/v1/skill_stats?select=skill&student_id=eq.${S1.id}`);
  check("deleting the only attempt empties the student's mastery", r.ok && Array.isArray(after.body) && after.body.length === 0, { del: r.status, after: after.body });
  r = await rpc(T1, "submit_attempt", { p_quiz_id: QB.id, p_title: "sg2", p_question_ids: QB.question_ids, p_answers: {}, p_flags: {}, p_timed: false });
  check("student 1 submits again (attempt kept for the delete test)", r.ok, r);
} catch (e) {
  check("test run finished", false, String(e.message || e));
} finally {
  for (const [t, id] of made) {
    const d = await api(t, "rest/v1/rpc/delete_student", { method: "POST", body: { student: id } });
    check("a throwaway student (with attempts and mastery) can be deleted", d.ok, d);
  }
}

console.log(failures ? `\n${failures} test(s) failed.` : "\nAll tests passed.");
process.exit(failures ? 1 : 0);
