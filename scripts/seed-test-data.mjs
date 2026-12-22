// Fills YOUR TEST PROJECT with a small set of original practice questions,
// three quizzes and a test student. TEST PROJECT ONLY. Safe to run again.
//
// Usage (bash):
//   TUTOR_USERNAME=admin TUTOR_PASSWORD='...' STUDENT_PASSWORD='...' node scripts/seed-test-data.mjs
// STUDENT_PASSWORD (10+ characters) becomes test-student's password. It is
// never printed or saved anywhere by this script.
//
// Creates (or refreshes):
//   * 7 original questions (cb_id TEST-1 ... TEST-7), with answers in question_keys
//   * quizzes "[Test] A" and "[Test] B", opened for the student, and
//     "[Test] C (locked)", not opened, so the tests can try a locked question
//   * the student "test-student", created through the create-student function,
//     with STUDENT_PASSWORD as its password
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const TEST_PROJECT_REFS = ["wasdzigsabcpgyqjubio"];
const STUDENT = { name: "Test Student", username: "test-student" };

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
const { TUTOR_USERNAME, TUTOR_PASSWORD, STUDENT_PASSWORD } = process.env;
if (!TUTOR_USERNAME || !TUTOR_PASSWORD) {
  console.error("Set TUTOR_USERNAME and TUTOR_PASSWORD (your TEST tutor account).");
  process.exit(1);
}
if (!STUDENT_PASSWORD || STUDENT_PASSWORD.length < 10) {
  console.error("Set STUDENT_PASSWORD (10+ characters) for test-student.");
  process.exit(1);
}

// Original questions written for testing. Not from any published test.
const Q = [
  { cb_id: "TEST-1", skill: "lin1", difficulty: "Easy", type: "mcq", tag: "Solve for x",
    stem: "If $3x + 5 = 20$, what is the value of $x$?", choices: ["3", "5", "15", "25/3"], correct: 1,
    steps: ["Subtract 5 from both sides: $3x = 15$.", "Divide by 3: $x = 5$."], tip: "Undo the addition before the multiplication." },
  { cb_id: "TEST-2", skill: "lin1", difficulty: "Medium", type: "spr", tag: "Solve for x",
    stem: "If $4x - 1 = 2$, what is the value of $x$?", answer: "3/4",
    steps: ["Add 1 to both sides: $4x = 3$.", "Divide by 4: $x = \\frac{3}{4}$, or $0.75$."], tip: "A fraction or a decimal are both accepted." },
  { cb_id: "TEST-3", skill: "lin1", difficulty: "Hard", type: "mcq", tag: "Number of solutions",
    stem: "For which value of $k$ does the equation $2(x + 3) = 2x + k$ have infinitely many solutions?",
    choices: ["0", "3", "6", "No value of $k$"], correct: 2,
    steps: ["Expand the left side: $2x + 6 = 2x + k$.", "Both sides are identical for every $x$ only when $k = 6$."], tip: "Infinitely many solutions means both sides are the same expression." },
  { cb_id: "TEST-4", skill: "nleq", difficulty: "Medium", type: "spr", tag: "Quadratics",
    stem: "What is one possible value of $x$ if $x^2 - 5x + 6 = 0$?", answer: "2;3",
    steps: ["Factor: $(x - 2)(x - 3) = 0$.", "So $x = 2$ or $x = 3$. Either answer is accepted."], tip: "Look for two numbers that multiply to 6 and add to 5." },
  { cb_id: "TEST-5", skill: "nleq", difficulty: "Hard", type: "mcq", tag: "Quadratics",
    stem: "How many real solutions does $x^2 + 4 = 0$ have?", choices: ["0", "1", "2", "Infinitely many"], correct: 0,
    steps: ["$x^2 = -4$.", "A real number squared is never negative, so there is no real solution."], tip: "Check the sign before taking a square root." },
  { cb_id: "TEST-6", skill: "pct", difficulty: "Easy", type: "spr", tag: "Percent of a number",
    stem: "What is 15% of 200?", answer: "30",
    steps: ["$15\\% = 0.15$.", "$0.15 \\times 200 = 30$."], tip: "Move the decimal point two places to turn a percent into a decimal." },
  { cb_id: "TEST-7", skill: "pct", difficulty: "Medium", type: "mcq", tag: "Percent change",
    stem: "A price rises from \\$40 to \\$50. By what percent did it increase?", choices: ["10%", "20%", "25%", "50%"], correct: 2,
    steps: ["The increase is $50 - 40 = 10$.", "$\\frac{10}{40} = 0.25 = 25\\%$."], tip: "Divide the change by the ORIGINAL value." },
];
const KEY_FIELDS = ["correct", "answer", "steps", "tip", "methods"];

async function signIn(username, password) {
  const r = await fetch(`${BASE}/auth/v1/token?grant_type=password`, {
    method: "POST", headers: { apikey: KEY, "Content-Type": "application/json" },
    body: JSON.stringify({ email: `${username}@${DOMAIN}`, password }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(`Sign-in failed for ${username}: ${j.error_description || j.msg || r.status}`);
  return j.access_token;
}
let T;
async function api(pathAndQuery, { method = "GET", body, prefer = "return=representation" } = {}) {
  const r = await fetch(`${BASE}/${pathAndQuery}`, {
    method,
    headers: { apikey: KEY, Authorization: `Bearer ${T}`, "Content-Type": "application/json", Prefer: prefer },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await r.text();
  const j = text ? JSON.parse(text) : null;
  if (!r.ok) throw new Error(`${method} ${pathAndQuery.split("?")[0]}: ${j?.message || j?.error || r.status}`);
  return j;
}

T = await signIn(TUTOR_USERNAME, TUTOR_PASSWORD);

// 1. Questions (readable part), then their answers (tutor-only table)
const saved = await api("rest/v1/questions?on_conflict=cb_id", {
  method: "POST", prefer: "resolution=merge-duplicates,return=representation",
  body: Q.map((q) => { const o = { ...q }; KEY_FIELDS.forEach((f) => delete o[f]); if (q.type !== "mcq") o.choices = null; return o; }),
});
const idOf = new Map(saved.map((q) => [q.cb_id, q.id]));
await api("rest/v1/question_keys?on_conflict=question_id", {
  method: "POST", prefer: "resolution=merge-duplicates,return=minimal",
  body: Q.map((q) => ({ question_id: idOf.get(q.cb_id), correct: q.type === "mcq" ? q.correct : null,
    answer: q.type === "spr" ? q.answer : null, steps: q.steps, tip: q.tip, methods: null })),
});
console.log(`Questions: ${saved.length} saved, with their answers in question_keys.`);

// 2. Quizzes: remove old test quizzes (their access rows go with them), then create
await api("rest/v1/quizzes?title=like.%5BTest%5D*", { method: "DELETE", prefer: "return=minimal" });
const ids = (...c) => c.map((x) => idOf.get(x));
const quizzes = await api("rest/v1/quizzes", { method: "POST", body: [
  { skill: "lin1", level: "All", seq: 901, title: "[Test] A", label: "Test A", auto: false, question_ids: ids("TEST-1", "TEST-2", "TEST-3") },
  { skill: "nleq", level: "All", seq: 902, title: "[Test] B", label: "Test B", auto: false, question_ids: ids("TEST-4", "TEST-5") },
  { skill: "pct",  level: "All", seq: 903, title: "[Test] C (locked)", label: "Test C", auto: false, question_ids: ids("TEST-6", "TEST-7") },
] });
console.log(`Quizzes: ${quizzes.map((z) => z.title).join(", ")}.`);

// 3. The test student, through the create-student function (public sign-up is closed)
const password = STUDENT_PASSWORD;
let student = (await api(`rest/v1/profiles?username=eq.${STUDENT.username}&select=id`))[0];
if (!student) {
  const r = await fetch(`${BASE}/functions/v1/create-student`, {
    method: "POST", headers: { apikey: KEY, Authorization: `Bearer ${T}`, "Content-Type": "application/json" },
    body: JSON.stringify({ ...STUDENT, password }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(`create-student: ${j.error || r.status}`);
  student = { id: j.id };
} else {
  await api("rest/v1/rpc/set_student_password", { method: "POST", prefer: "return=minimal",
    body: { student: student.id, new_password: password } });
}

// 4. Open A and B for the student; C stays locked
await api("rest/v1/access?on_conflict=student_id,quiz_id", {
  method: "POST", prefer: "resolution=ignore-duplicates,return=minimal",
  body: quizzes.filter((z) => !/locked/.test(z.title)).map((z) => ({ student_id: student.id, quiz_id: z.id })),
});
console.log(`Student: ${STUDENT.username}, password set from STUDENT_PASSWORD (quizzes A and B open, C locked).`);
