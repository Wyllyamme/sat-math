// Moves question images from the old JSON packs (figures/<skill>.json, each a
// map key -> data URL) into the private Storage bucket "figures", one object
// per key, named exactly like the key. See docs/PRODUCTION-SETUP.md step 6.
//
// Run it in the repository that HAS the packs (Thomas's), from its root, with
// that repository's config.js. It signs in as the TUTOR (the storage rules let
// the tutor upload): no service role key.
//
//   TUTOR_USERNAME=... TUTOR_PASSWORD=... node scripts/upload-figure-packs.mjs --project-ref=<ref>
//       inventory only: reads the packs and the questions, changes nothing
//   ... node scripts/upload-figure-packs.mjs --project-ref=<ref> --upload
//       uploads every image a question uses; never overwrites an existing one
//
// --project-ref must match the project in config.js, so it cannot run on the
// wrong project by accident. It prints keys and counts only, never image data,
// question text or answers. Safe to run again: images already there are kept.
import { readFileSync, readdirSync, existsSync } from "node:fs";
import path from "node:path";

const ALLOWED = { "image/png": 1, "image/jpeg": 1, "image/webp": 1 };   // same as 05_figures_storage.sql
const MAX_BYTES = 2 * 1024 * 1024;
const BUCKET = "figures";

const arg = (k) => process.argv.find((a) => a.startsWith(`--${k}=`))?.split("=")[1];
const UPLOAD = process.argv.includes("--upload");
const conf = readFileSync("config.js", "utf8");
const pick = (k) => (conf.match(new RegExp(k + '\\s*:\\s*"([^"]+)"')) || [])[1];
const BASE = (pick("SUPABASE_URL") || "").replace(/\/$/, "");
const KEY = pick("SUPABASE_ANON_KEY");
const DOMAIN = pick("LOGIN_DOMAIN") || "eleves.satmath.app";
const ref = BASE.match(/^https:\/\/([a-z0-9]+)\.supabase\.co$/)?.[1];
const want = arg("project-ref");
if (!want || want !== ref) {
  console.error(`STOP: pass --project-ref=<ref> matching config.js (config.js has "${ref ?? "none"}").`);
  process.exit(1);
}
const { TUTOR_USERNAME, TUTOR_PASSWORD } = process.env;
if (!TUTOR_USERNAME || !TUTOR_PASSWORD) {
  console.error("Set TUTOR_USERNAME and TUTOR_PASSWORD (the tutor account of this project).");
  process.exit(1);
}
if (!existsSync("figures")) {
  console.error("STOP: no figures/ folder here. Run this in the repository that has the JSON packs.");
  process.exit(1);
}

// ---- 1. Read the packs
const packs = readdirSync("figures").filter((f) => f.endsWith(".json"));
const images = new Map();            // key -> {pack, type, bytes}
const conflicts = new Set(), notData = new Set();
for (const f of packs) {
  let m;
  try { m = JSON.parse(readFileSync(path.join("figures", f), "utf8")); }
  catch { console.error(`STOP: figures/${f} is not valid JSON.`); process.exit(1); }
  for (const [k, v] of Object.entries(m)) {
    const d = typeof v === "string" && v.match(/^data:([^;,]+)((?:;[^;,]+)*?)(;base64)?,(.*)$/s);
    if (!d) { notData.add(k); continue; }
    const bytes = d[3] ? Buffer.from(d[4], "base64") : Buffer.from(decodeURIComponent(d[4]), "utf8");
    const prev = images.get(k);
    if (prev && !prev.bytes.equals(bytes)) conflicts.add(k);
    if (!prev) images.set(k, { pack: f, type: d[1].toLowerCase(), bytes });
  }
}

// ---- 2. Sign in as the tutor, list the keys the questions use
async function json(r) { try { return await r.json(); } catch { return {}; } }
const tok = await fetch(`${BASE}/auth/v1/token?grant_type=password`, {
  method: "POST", headers: { apikey: KEY, "Content-Type": "application/json" },
  body: JSON.stringify({ email: `${TUTOR_USERNAME}@${DOMAIN}`, password: TUTOR_PASSWORD }),
});
const session = await json(tok);
if (!tok.ok) { console.error(`STOP: tutor sign-in failed (${session.error_description || session.msg || tok.status}).`); process.exit(1); }
const H = { apikey: KEY, Authorization: `Bearer ${session.access_token}` };
const me = await (await fetch(`${BASE}/rest/v1/profiles?select=role&id=eq.${session.user.id}`, { headers: H })).json();
if (me?.[0]?.role !== "tutor") { console.error("STOP: this account is not the tutor."); process.exit(1); }

const used = new Set();
for (let from = 0; ; from += 1000) {
  const r = await fetch(`${BASE}/rest/v1/questions?select=image,choice_images&order=id&limit=1000&offset=${from}`, { headers: H });
  if (!r.ok) { console.error(`STOP: could not read questions (${r.status}).`); process.exit(1); }
  const rows = await r.json();
  for (const q of rows) {
    if (q.image) used.add(q.image);
    if (Array.isArray(q.choice_images)) q.choice_images.forEach((k) => k && used.add(String(k)));
  }
  if (rows.length < 1000) break;
}

// ---- 3. Report
const types = {};
let biggest = 0;
for (const [, v] of images) { types[v.type] = (types[v.type] || 0) + 1; biggest = Math.max(biggest, v.bytes.length); }
const missing = [...used].filter((k) => !images.has(k));
const refused = [...used].filter((k) => images.has(k) && (!ALLOWED[images.get(k).type] || images.get(k).bytes.length > MAX_BYTES));
const unused = [...images.keys()].filter((k) => !used.has(k)).length;
console.log(`Packs: ${packs.length}. Images in packs: ${images.size}. Types: ${JSON.stringify(types)}. Biggest: ${biggest} bytes.`);
console.log(`Keys used by questions: ${used.size}. In no pack: ${missing.length}. Not a data URL: ${notData.size}. Unused pack images (not uploaded): ${unused}.`);
console.log(`Same key, different image in two packs: ${conflicts.size}${conflicts.size ? " -> " + [...conflicts].join(", ") : ""}`);
console.log(`Used but refused by the bucket (type or > 2 MB): ${refused.length}${refused.length ? " -> " + refused.map((k) => `${k} (${images.get(k).type}, ${images.get(k).bytes.length} B)`).join(", ") : ""}`);
if (missing.length) console.log(`In no pack (these questions show "Figure not available"): ${missing.join(", ")}`);

if (!UPLOAD) { console.log("\nInventory only: nothing was changed. Add --upload to upload."); process.exit(0); }
if (conflicts.size || refused.length) {
  console.error("\nSTOP: fix the conflicts or refused images above first (see docs/PRODUCTION-SETUP.md step 6). Nothing was uploaded.");
  process.exit(1);
}

// ---- 4. Upload what the questions use; never overwrite
let ok = 0, already = 0, failed = 0;
for (const k of used) {
  const img = images.get(k);
  if (!img) continue;
  const r = await fetch(`${BASE}/storage/v1/object/${BUCKET}/${encodeURIComponent(k)}`, {
    method: "POST",
    headers: { ...H, "Content-Type": img.type, "x-upsert": "false", "cache-control": "max-age=3600" },
    body: img.bytes,
  });
  if (r.ok) { ok++; continue; }
  const b = await json(r);
  if (/exist|duplicate/i.test(`${b.error} ${b.message}`) || String(b.statusCode) === "409") { already++; continue; }
  failed++;
  console.log(`FAILED ${k}: ${r.status} ${b.message || b.error || ""}`);
}
console.log(`\nUploaded: ${ok}. Already there (kept): ${already}. Failed: ${failed}.`);
process.exit(failed ? 1 : 0);
