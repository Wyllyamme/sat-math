// Tests for the create-student Edge Function. TEST PROJECT ONLY.
//
// Usage (bash):
//   TUTOR_USERNAME=admin TUTOR_PASSWORD='...' node scripts/test-create-student.mjs
//
// Reads the URL and public key from config.js and refuses to run unless that
// URL is one of the test projects listed below. Creates throwaway "test-..."
// students and deletes them at the end.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

// Projects these tests may touch. Add a ref here only for a TEST project.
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

const FN = `${BASE}/functions/v1/create-student`;
const json = { apikey: KEY, "Content-Type": "application/json" };
const toCleanUp = new Set();
let failures = 0;

function check(label, ok, detail) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${label}${ok ? "" : `\n      got: ${JSON.stringify(detail)}`}`);
  if (!ok) failures++;
}
async function signIn(username, password) {
  const r = await fetch(`${BASE}/auth/v1/token?grant_type=password`, {
    method: "POST", headers: json,
    body: JSON.stringify({ email: `${username}@${DOMAIN}`, password }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(`Sign-in failed for ${username}: ${j.error_description || j.msg || r.status}`);
  return j.access_token;
}
async function createStudent(token, body) {
  const headers = { ...json };
  if (token) headers.Authorization = `Bearer ${token}`;
  const r = await fetch(FN, { method: "POST", headers, body: JSON.stringify(body) });
  let j = {};
  try { j = await r.json(); } catch { /* empty body */ }
  if (r.ok && j.id) toCleanUp.add(j.id);
  return { status: r.status, body: j };
}

const stamp = Date.now().toString(36);
const student = { name: "Test Student", username: `test-${stamp}`, password: `Pw-${stamp}-1` };
let tutorToken;

try {
  // 1. Signed-out visitor
  let r = await createStudent(null, { ...student, username: `test-${stamp}-anon` });
  check("signed-out visitor is refused (401)", r.status === 401, r);
  r = await createStudent(KEY, { ...student, username: `test-${stamp}-key` });
  check("public key alone is refused (401)", r.status === 401, r);

  // 2. Tutor
  tutorToken = await signIn(TUTOR_USERNAME, TUTOR_PASSWORD);
  r = await createStudent(tutorToken, student);
  check("tutor can create a student (200)", r.status === 200 && !!r.body.id, r);
  if (r.body.id) {
    const p = await fetch(`${BASE}/rest/v1/profiles?id=eq.${r.body.id}&select=role,username`, {
      headers: { ...json, Authorization: `Bearer ${tutorToken}` },
    }).then((x) => x.json());
    check("new account is a student", p[0]?.role === "student" && p[0]?.username === student.username, p);
  }
  r = await createStudent(tutorToken, { ...student, username: "Bad Name!" });
  check("invalid username is refused (400)", r.status === 400, r);
  r = await createStudent(tutorToken, { ...student, username: `test-${stamp}-short`, password: "short-9ch" });
  check("password under 10 characters is refused (400)", r.status === 400 && r.body.code === "bad_password", r);

  // 3. Student
  const studentToken = await signIn(student.username, student.password);
  r = await createStudent(studentToken, { ...student, username: `test-${stamp}-b` });
  check("student is refused (403)", r.status === 403, r);

  // 4. Duplicate username
  r = await createStudent(tutorToken, { ...student, name: "Duplicate" });
  check("duplicate username is refused (409)", r.status === 409 && r.body.code === "username_taken", r);

  // 5. The old hole: public sign-up with the public key
  const s = await fetch(`${BASE}/auth/v1/signup`, {
    method: "POST", headers: json,
    body: JSON.stringify({ email: `test-${stamp}-pub@${DOMAIN}`, password: `Pw-${stamp}-2` }),
  });
  const sj = await s.json().catch(() => ({}));
  const pubId = sj.user?.id || sj.id;
  if (s.ok && pubId) toCleanUp.add(pubId);
  check("public sign-up is refused", !s.ok, { status: s.status, body: sj });
} catch (e) {
  check("test run finished", false, String(e.message || e));
} finally {
  // Delete every account these tests created
  if (tutorToken) {
    for (const id of toCleanUp) {
      const d = await fetch(`${BASE}/rest/v1/rpc/delete_student`, {
        method: "POST", headers: { ...json, Authorization: `Bearer ${tutorToken}` },
        body: JSON.stringify({ student: id }),
      });
      if (!d.ok) console.log(`WARNING: could not delete test account ${id} (${d.status}); delete it in the dashboard.`);
    }
  }
}

console.log(failures ? `\n${failures} test(s) failed.` : "\nAll tests passed.");
process.exit(failures ? 1 : 0);
