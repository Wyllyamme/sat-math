// Tests for submit_attempt and the database grading. TEST PROJECT ONLY.
//
// Usage (bash):
//   STUDENT_USERNAME=... STUDENT_PASSWORD='...' TUTOR_USERNAME=admin TUTOR_PASSWORD='...' \
//     node scripts/test-submit-attempt.mjs
//
// Part 1 compares, case by case, the grading code in app.js (toNum, sprMatch,
// sprCorrect, isRight, taken from the file itself) with the database's copy.
// Part 2 signs in as a student and submits: right, wrong, blank, equivalent
// fraction, several accepted answers, quiz ID only, locked question, fake score.
// The student needs opened quizzes with at least one multiple-choice and one
// free-response question. Test attempts are deleted at the end (as the tutor).
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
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
const { STUDENT_USERNAME, STUDENT_PASSWORD, TUTOR_USERNAME, TUTOR_PASSWORD } = process.env;
if (!STUDENT_USERNAME || !STUDENT_PASSWORD || !TUTOR_USERNAME || !TUTOR_PASSWORD) {
  console.error("Set STUDENT_USERNAME, STUDENT_PASSWORD, TUTOR_USERNAME and TUTOR_PASSWORD (TEST accounts).");
  process.exit(1);
}

// The browser's grading code, straight from app.js
const appJs = readFileSync(path.join(root, "app.js"), "utf8");
const from = appJs.indexOf("function toNum(");
const to = appJs.indexOf("/* ---------- answers and solutions");
if (from < 0 || to < from) { console.error("Could not find the grading code in app.js."); process.exit(1); }
const JS = new Function(appJs.slice(from, to) + "\nreturn {toNum, sprCorrect, isRight, answersOf};")();

let failures = 0, skipped = 0;
function check(label, ok, detail) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${label}${ok ? "" : `\n      got: ${JSON.stringify(detail).slice(0, 400)}`}`);
  if (!ok) failures++;
}
const skip = (label, why) => { console.log(`SKIP  ${label}: ${why}`); skipped++; };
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

const created = new Set();
let tutor;
try {
  const student = await signIn(STUDENT_USERNAME, STUDENT_PASSWORD);
  tutor = await signIn(TUTOR_USERNAME, TUTOR_PASSWORD);
  const S = student.token;

  // ---------------- Part 1: database grading == app.js grading ----------------
  const spr = [
    ["3", "3"], ["3.0", "3"], [" 3 ", "3"], ["4", "3"], ["", "3"], ["abc", "3"],
    ["1/2", "1/2"], ["2/4", "1/2"], ["0.5", "1/2"], [".5", "1/2"], ["-1/2", "-1/2"], ["1/-2", "-1/2"],
    ["-.5", "-1/2"], ["1/0", "1/0"], ["0/5", "0"], ["5/1", "5"],
    [".3333", "1/3"], [".3334", "1/3"], [".333", "1/3"], [".33", "1/3"], ["0.3333", "1/3"], [".3332", "1/3"],
    ["0.6667", "2/3"], [".6666", "2/3"], [".667", "2/3"], [".666", "2/3"], ["0.66", "2/3"],
    ["2,048", "2048"], ["2,5", "2.5"], ["2,5", "5/2"], ["1,234.5", "1234.5"], ["1,2,3", "1.23"], ["12,34", "12.34"],
    ["10/3", "10/3;15/4"], ["15/4", "10/3;15/4"], ["3.75", "10/3; 15/4"], ["4", "10/3;15/4"], ["7", " ; 7 ;"],
    ["X+1", "x + 1"], ["2 / 4", "1/2"], ["1 000", "1000"], ["1e3", "1000"],
    ["0.1", "1/10"], ["0.30000000000000004", "0.3"], ["9".repeat(400), "9".repeat(400)],
    ["0." + "0".repeat(400) + "1", "0"], ["-" + "9".repeat(400), "5"],
  ];
  const mcq = [[2, 2], ["2", 2], [1, 2], ["", 0], [" 1 ", 1], ["1.0", 1], [true, 1], [false, 0], ["abc", 0], [null, 0]];
  let mismatches = 0;
  const showMismatch = (kind, given, key, js, db) => {
    mismatches++;
    console.log(`      ${kind} given=${JSON.stringify(given).slice(0, 40)} key=${JSON.stringify(key).slice(0, 40)}: app.js=${js} database=${db}`);
  };
  for (const [given, answer] of spr) {
    const js = JS.isRight({ type: "spr", answer }, given);
    const r = await api(S, "rpc/sat_is_right", { method: "POST", body: { qtype: "spr", correct: null, answer, given } });
    if (!r.ok || r.body !== js) showMismatch("spr", given, answer, js, r.ok ? r.body : r.body?.message);
  }
  for (const [given, correct] of mcq) {
    const js = JS.isRight({ type: "mcq", correct }, given);
    const r = await api(S, "rpc/sat_is_right", { method: "POST", body: { qtype: "mcq", correct, answer: null, given } });
    if (!r.ok || r.body !== js) showMismatch("mcq", given, correct, js, r.ok ? r.body : r.body?.message);
  }
  check(`database grading matches app.js on ${spr.length + mcq.length} cases`, mismatches === 0, { mismatches });

  // ---------------- Part 2: submit_attempt as a student ----------------
  const visible = (await api(S, "questions?select=id,type")).body || [];
  const keys = new Map(((await api(tutor.token, "question_keys?select=*")).body || []).map((k) => [k.question_id, k]));
  const open = visible.filter((q) => keys.has(q.id)).map((q) => ({ ...q, ...keys.get(q.id) }));
  const mc = open.find((q) => q.type === "mcq" && Number.isInteger(q.correct));
  const fr = open.find((q) => q.type === "spr" && JS.toNum(JS.answersOf(q.answer)[0]) !== null);
  const multi = open.find((q) => q.type === "spr" && JS.answersOf(q.answer).length > 1);
  if (!open.length) throw new Error("This student sees no question: open a quiz for them first.");

  const submit = async (ids, answers = {}, quizId = null) => {
    const r = await api(S, "rpc/submit_attempt", { method: "POST", body: {
      p_quiz_id: quizId, p_title: "Grading test", p_question_ids: ids, p_answers: answers, p_flags: {}, p_timed: false } });
    if (r.ok && r.body?.attempt?.id) created.add(r.body.attempt.id);
    return r;
  };
  const scoreOf = (r) => (r.ok ? `${r.body.attempt.score}/${r.body.attempt.total}` : r.body?.message);

  if (mc) {
    let r = await submit([mc.id], { [mc.id]: mc.correct });
    check("right answer scores 1/1", scoreOf(r) === "1/1", scoreOf(r));
    r = await submit([mc.id], { [mc.id]: (mc.correct + 1) % Math.max(2, (mc.choices || []).length || 4) });
    check("wrong answer scores 0/1", scoreOf(r) === "0/1", scoreOf(r));
    r = await submit([mc.id], {});
    check("blank answer scores 0/1", scoreOf(r) === "0/1" && r.body.attempt.results[mc.id] === false, r.body?.attempt?.results);
  } else skip("right / wrong / blank", "no multiple-choice question is open to this student");

  if (fr) {
    const a = JS.answersOf(fr.answer)[0], n = JS.toNum(a);
    let frac = null;
    for (let d = 1; d <= 1000 && !frac; d++) {
      const num = n * d;
      if (Math.abs(num - Math.round(num)) < 1e-9) frac = `${Math.round(num) * 3}/${d * 3}`;
    }
    if (frac && frac !== a) {
      const r = await submit([fr.id], { [fr.id]: frac });
      check(`equivalent fraction "${frac}" for "${a}" scores 1/1`, scoreOf(r) === "1/1", scoreOf(r));
    } else skip("equivalent fraction", `no simple fraction for "${a}"`);
  } else skip("equivalent fraction", "no free-response question with a numeric answer is open");

  if (multi) {
    const second = JS.answersOf(multi.answer)[1];
    const r = await submit([multi.id], { [multi.id]: second });
    check(`second accepted answer "${second}" scores 1/1`, scoreOf(r) === "1/1", scoreOf(r));
  } else skip("several accepted answers", 'no question with "a;b" answers is open');

  const quizzes = (await api(S, "quizzes?select=id,question_ids&limit=1")).body || [];
  if (quizzes[0]) {
    const r = await submit(null, {}, quizzes[0].id);
    const want = new Set(quizzes[0].question_ids).size;
    check("quiz ID only: grades that quiz's questions", r.ok && r.body.attempt.total === want, scoreOf(r));
  }

  const all = (await api(tutor.token, "questions?select=id")).body || [];
  const seen = new Set(visible.map((q) => q.id));
  const locked = all.map((q) => q.id).find((id) => !seen.has(id));
  if (locked != null) {
    const r = await submit([locked], { [locked]: keys.get(locked)?.correct ?? keys.get(locked)?.answer });
    check("locked question is refused", !r.ok, scoreOf(r));
    const mixed = await submit([open[0].id, locked], {});
    check("an attempt mixing open and locked questions is refused", !mixed.ok, scoreOf(mixed));
  } else skip("locked question", "every question is open to this student; close one quiz first");

  // Fake score, three ways
  const one = open[0].id;
  const fake = await api(S, "attempts", { method: "POST", body: {
    student_id: student.id, title: "fake", question_ids: [one], answers: {}, flags: {}, score: 1, total: 1 } });
  if (fake.ok && fake.body?.[0]?.id) created.add(fake.body[0].id);
  check("inserting an attempt directly is refused", !fake.ok, fake);
  const withScore = await api(S, "rpc/submit_attempt", { method: "POST", body: {
    p_quiz_id: null, p_title: "fake", p_question_ids: [one], p_answers: {}, p_flags: {}, p_timed: false, p_score: 1, p_total: 1 } });
  if (withScore.ok && withScore.body?.attempt?.id) created.add(withScore.body.attempt.id);
  check("sending a score to submit_attempt is refused", !withScore.ok, withScore);
  const honest = await submit([one], {});
  const row = honest.ok ? (await api(S, `attempts?id=eq.${honest.body.attempt.id}&select=score,total`)).body?.[0] : null;
  check("the saved score is the database's (blank = 0)", row?.score === 0 && row?.total === 1, row);
  const edit = honest.ok ? await api(S, `attempts?id=eq.${honest.body.attempt.id}`, { method: "PATCH", body: { score: 1 } }) : null;
  const after = honest.ok ? (await api(S, `attempts?id=eq.${honest.body.attempt.id}&select=score`)).body?.[0] : null;
  check("a student cannot change a saved score", !!edit && after?.score === 0, { edit: edit?.status, after });
} catch (e) {
  check("test run finished", false, String(e.message || e));
} finally {
  for (const id of tutor ? created : []) {
    const d = await api(tutor.token, `attempts?id=eq.${id}`, { method: "DELETE" });
    if (!d.ok) console.log(`WARNING: could not delete test attempt ${id} (${d.status}).`);
  }
}

console.log(failures ? `\n${failures} test(s) failed.` : `\nAll tests passed${skipped ? ` (${skipped} skipped)` : ""}.`);
process.exit(failures ? 1 : 0);
