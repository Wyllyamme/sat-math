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

// Same model as sat_ability() in 12_suggestions_v2.sql: item response theory,
// difficulty Easy -1 / Medium 0 / Hard +1, guessing 0.25 on 4-choice questions,
// weights 0.9 per earlier day (all the same here: one day), normal prior.
function ability(ys, bs, cs, ws, mu, v) {
  let th = mu;
  for (let it = 0; it < 40; it++) {
    let g = -(th - mu) / v, inf = 1 / v;
    ys.forEach((y, i) => {
      let s = 1 / (1 + Math.exp(-(th - bs[i])));
      s = Math.min(Math.max(s, 1e-9), 1 - 1e-9);
      const pr = cs[i] + (1 - cs[i]) * s, d = (1 - cs[i]) * s * (1 - s);
      g += ws[i] * ((y ? 1 : 0) - pr) * d / (pr * (1 - pr));
      inf += ws[i] * d * d / (pr * (1 - pr));
    });
    const step = g / inf;
    th = Math.min(4, Math.max(-4, th + step));
    if (Math.abs(step) < 1e-7) break;
  }
  return th;
}
const DIFF = { Easy: -1, Medium: 0, Hard: 1 };

const made = [];
try {
  const A = await signIn(TUTOR_USERNAME, TUTOR_PASSWORD), B = await signIn(TUTOR2_USERNAME, TUTOR2_PASSWORD);
  const TA = A.access_token, TB = B.access_token;
  const quizzes = (await api(TA, "rest/v1/quizzes?select=id,title,question_ids&title=in.(%22%5BTest%5D%20A%22,%22%5BTest%5D%20B%22)")).body || [];
  const QA = quizzes.find((q) => q.title === "[Test] A"), QB = quizzes.find((q) => q.title === "[Test] B");
  if (!QA || !QB) throw new Error('Quizzes "[Test] A" / "[Test] B" not found: run scripts/seed-test-data.mjs first.');
  const allIds = [...QA.question_ids, ...QB.question_ids];
  const qs = (await api(TA, `rest/v1/questions?select=id,skill,difficulty,type&id=in.(${allIds.join(",")})`)).body || [];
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
  r = await api(TA, `rest/v1/skill_stats?select=*&student_id=eq.${S1.id}`);
  const st = r.body || [];
  const skillA = Q.get(ids[0])?.skill;
  const row = st.find((x) => x.skill === skillA);
  check("skill_stats has a row for the attempt's skill", !!row, st);
  if (row && att) {
    const res = ids.map((id) => ({ ok: !!att.results[id], b: DIFF[Q.get(id).difficulty], c: Q.get(id).type === "mcq" ? 0.25 : 0 }));
    const right = res.filter((x) => x.ok).length;
    check("answered and correct match the attempt", row.answered === ids.length && row.correct === right, row);
    const ys = res.map((x) => x.ok), bs = res.map((x) => x.b), cs = res.map((x) => x.c), ws = res.map(() => 1);
    const mu = ability(ys, bs, cs, ws, 0, 1);            // overall level (all answers are this skill)
    const th = ability(ys, bs, cs, ws, mu, 1);
    const exp = Math.round(1000 / (1 + Math.exp(-th))) / 1000;
    check("the level follows the documented model", Math.abs(Number(row.mastery) - exp) < 0.0015 && Math.abs(Number(row.ability) - th) < 0.0015,
          { db: [row.mastery, row.ability], expected: [exp, th] });
    check("one day of practice counted", row.sessions === 1, row);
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
  r = await api(TA, `rest/v1/skill_stats?select=avg_seconds&student_id=eq.${S1.id}&skill=eq.${skillA}`);
  check("the average time is recalculated", Number(r.body?.[0]?.avg_seconds) === 21, r.body);

  // --- who can read the stats
  r = await api(T1, `rest/v1/skill_stats?select=skill&student_id=eq.${S1.id}`);
  check("a student cannot read their own levels", Array.isArray(r.body) && r.body.length === 0, r.body);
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

  // --- the choice, for a real student (S2: no attempts; [Test] A = 3 questions of one skill)
  r = await rpc(T2, "my_suggestion", {});
  const sg = r.body;
  check("a new student gets a 'new' suggestion of 10 questions", r.ok && sg?.kind === "new" && sg?.n === 10 && sg?.skill === skillA, r);
  check("the student's suggestion carries no score",
        !!sg && Object.keys(sg).every((k) => ["skill", "kind", "level", "n", "praise"].includes(k)), sg);
  r = await rpc(TA, "tutor_suggestion", { p_student: S2.id });
  check("their tutor gets the same choice, with lost and stuck lists",
        r.ok && r.body?.skill === sg?.skill && Array.isArray(r.body?.lost) && Array.isArray(r.body?.stuck), r);
  r = await rpc(TB, "tutor_suggestion", { p_student: S2.id });
  check("another tutor cannot ask for it", !r.ok, r);
  r = await rpc(T2, "tutor_suggestion", { p_student: S2.id });
  check("a student cannot ask for the tutor's version", !r.ok, r);
  r = await rpc(T2, "suggestion_for", { p_student: S2.id });
  check("nobody calls suggestion_for directly", !r.ok, r);
  await api(TA, `rest/v1/profiles?id=eq.${S2.id}`, { method: "PATCH", body: { suggest_skill: skillA } });
  r = await rpc(T2, "my_suggestion", {});
  check("a pinned skill comes first", r.body?.kind === "tutor" && r.body?.skill === skillA, r.body);
  await api(TA, `rest/v1/profiles?id=eq.${S2.id}`, { method: "PATCH", body: { suggest_on: false } });
  r = await rpc(T2, "my_suggestion", {});
  check("turned off: no suggestion", r.ok && r.body === null, r);
  r = await rpc(T2, "log_suggestion", { p_skill: skillA, p_source: "review" });
  check("a review can be logged", r.ok && Number.isInteger(r.body), r);

  // --- the choice, on made-up histories (sat_pick_suggestion is a pure calculation)
  const day = 86400000, now = Date.now(), ago = (d) => new Date(now - d * day).toISOString();
  const S = (skill, p, answered, d) => ({ skill, p, answered, last_at: ago(d) });
  const L = (skill, source, d, mastery, ratio = 0.5) => ({ skill, source, shown_at: ago(d), mastery, submitted: true, ratio });
  const pick = async (stats, open, log = [], pinned = null, prior = 0.5) =>
    (await rpc(TA, "sat_pick_suggestion", { p_stats: stats, p_open: open, p_pinned: pinned, p_log: log, p_prior: prior, p_now: new Date(now).toISOString() })).body;
  let x = await pick([S("lin1", 0.2, 8, 1)], { lin1: 10, pct: 10 });
  check("a lost skill (under 30% after 6+ answers) is never suggested, and is listed for the tutor", x?.skill === "pct" && x?.lost?.includes("lin1"), x);
  x = await pick([S("lin1", 0.2, 5, 1), S("pct", 0.6, 5, 1)], { lin1: 10, pct: 10 });
  check("…but under 6 answers it is not called lost yet", !x?.lost?.includes("lin1"), x);
  x = await pick([S("lin1", 0.5, 5, 1), S("pct", 0.5, 5, 1)], { lin1: 10, pct: 10 });
  check("same level: the skill worth more SAT points wins", x?.skill === "lin1" && x?.kind === "auto", x);
  x = await pick([S("lin1", 0.5, 5, 1), S("eqex", 0.9, 5, 1)], { lin1: 10, eqex: 10 });
  check("a skill at 80%+ is not practised as a weakness", x?.skill === "lin1", x);
  x = await pick([S("linf", 0.5, 5, 1), S("lin2", 0.55, 5, 1)], { linf: 10, lin2: 10 });
  check("a weak prerequisite comes first", x?.skill === "lin2", x);
  x = await pick([S("linf", 0.5, 5, 1), S("lin2", 0.7, 5, 1)], { linf: 10, lin2: 10 });
  check("…not when the prerequisite is at 60%+", x?.skill === "linf", x);
  x = await pick([S("linf", 0.5, 5, 1)], { linf: 10, lin2: 2 });
  check("…not when the prerequisite has under 3 questions open", x?.skill === "linf", x);
  x = await pick([S("lin1", 0.52, 9, 0.2), S("pct", 0.5, 5, 1)], { lin1: 10, pct: 10 }, [L("lin1", "auto", 1, 0.5), L("lin1", "auto", 0.3, 0.51)]);
  check("cooldown: twice the same skill with no gain, another one is suggested", x?.skill === "pct", x);
  x = await pick([S("lin1", 0.6, 9, 0.2), S("pct", 0.5, 5, 1)], { lin1: 10, pct: 10 }, [L("lin1", "auto", 1, 0.5), L("lin1", "auto", 0.3, 0.55)]);
  check("…no cooldown when it gained 5+ points", x?.skill === "lin1", x);
  x = await pick([S("lin1", 0.52, 9, 3), S("pct", 0.5, 5, 1)], { lin1: 10, pct: 10 }, [L("lin1", "auto", 5, 0.5), L("lin1", "auto", 3, 0.51)]);
  check("…no cooldown after 2 days", x?.skill === "lin1", x);
  x = await pick([S("lin1", 0.52, 12, 1)], { lin1: 10 }, [L("lin1", "auto", 9, 0.5), L("lin1", "auto", 6, 0.5), L("lin1", "auto", 3, 0.51)]);
  check("3+ suggestions with no gain: listed as 'no progress' for the tutor", x?.stuck?.includes("lin1"), x);
  x = await pick([S("pct", 0.9, 6, 30), S("lin1", 0.5, 5, 1)], { lin1: 10, pct: 10 });
  check("a strong skill untouched for 21+ days gets a 5-question refresher", x?.skill === "pct" && x?.kind === "review" && x?.n === 5, x);
  x = await pick([S("pct", 0.9, 6, 15), S("lin1", 0.5, 5, 1)], { lin1: 10, pct: 10 });
  check("…not before 21 days", x?.skill === "lin1", x);
  x = await pick([S("pct", 0.9, 6, 30), S("lin1", 0.5, 5, 1)], { lin1: 10, pct: 10 }, [L("pct", "review", 30, 0.9, 1)]);
  check("…after a good review, the next one waits 42 days", x?.skill === "lin1", x);
  x = await pick([S("pct", 0.9, 6, 30), S("lin1", 0.5, 5, 1)], { lin1: 10, pct: 10 }, [L("lin1", "auto", 3, 0.5), L("var1", "review", 2, 0.9, 0.5)]);
  check("…at most 1 suggestion in 4 is a review", x?.skill === "lin1", x);
  x = await pick([S("pct", 0.9, 6, 30), S("lin1", 0.9, 6, 1)], { lin1: 10, pct: 10 }, [L("var1", "review", 2, 0.9, 0.5)]);
  check("…unless nothing else is worth suggesting", x?.skill === "pct" && x?.kind === "review", x);
  x = await pick([S("lin1", 0.9, 6, 1)], { lin1: 10 });
  check("everything strong and recent: nothing to suggest", x?.skill === null, x);
  x = await pick([S("lin1", 0.5, 5, 1), S("pct", 0.85, 6, 1)], { lin1: 10, pct: 10 });
  check("the student is praised for a strong skill", x?.praise === "pct", x);
  x = await pick([S("lin1", 0.4, 5, 1)], { lin1: 10, pct: 10 }, [], "pct");
  check("the tutor's pin wins over everything", x?.skill === "pct" && x?.kind === "tutor", x);
  x = await pick([], { lin1: 2 });
  check("a skill with under 3 open questions is never suggested", x?.skill === null, x);

  // --- the model (sat_ability), on made-up answers
  const ab = async (y, b, c) => (await rpc(TA, "sat_ability", { p_y: [y], p_b: [b], p_c: [c], p_w: [1], p_mu: 0, p_var: 1 })).body;
  const easyMiss = await ab(false, -1, 0), hardMiss = await ab(false, 1, 0);
  check("missing an Easy question costs more than missing a Hard one", easyMiss < hardMiss, { easyMiss, hardMiss });
  const easyHit = await ab(true, -1, 0), hardHit = await ab(true, 1, 0);
  check("getting a Hard question right is worth more than an Easy one", hardHit > easyHit, { easyHit, hardHit });
  const mcqHit = await ab(true, 0, 0.25), sprHit = await ab(true, 0, 0);
  check("a right multiple-choice answer counts less than a right free-response one (guessing)", mcqHit < sprHit, { mcqHit, sprHit });
  const exp1 = ability([true], [1], [0], [1], 0, 1);
  check("the database and the reference model agree", Math.abs(hardHit - exp1) < 1e-4, { db: hardHit, js: exp1 });
  // an older hit (weight 0.9) and a recent miss (weight 1): the miss counts more
  r = await rpc(TA, "sat_ability", { p_y: [true, false], p_b: [0, 0], p_c: [0, 0], p_w: [0.9, 1], p_mu: 0, p_var: 1 });
  const rev = await rpc(TA, "sat_ability", { p_y: [true, false], p_b: [0, 0], p_c: [0, 0], p_w: [1, 0.9], p_mu: 0, p_var: 1 });
  check("an older session weighs less (0.9): a recent miss outweighs an older hit, and the other way round",
        r.body < 0 && rev.body > 0 && Math.abs(r.body + rev.body) < 1e-6, { recentMiss: r.body, recentHit: rev.body });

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
