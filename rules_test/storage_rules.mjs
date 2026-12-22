// ফাইলের সার্ভার নিয়ম পরীক্ষা (docs/storage.rules) — শুধু এই কম্পিউটারের নকল সার্ভারে, আসল ফাইল ছোঁয় না।
// চালানো: npx firebase-tools@14.27.0 emulators:exec --only storage --project demo-studymate "node rules_test/storage_rules.mjs"
const host = process.env.FIREBASE_STORAGE_EMULATOR_HOST;
if (!host) throw new Error('Run this through "firebase emulators:exec"');
const project = 'demo-studymate';
const base = `http://${host}/v0/b/${project}.appspot.com/o`;
const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const auth = (uid) => {
  if (!uid) return {};
  if (uid === 'owner') return { Authorization: 'Bearer owner' };
  const now = Math.floor(Date.now() / 1000);
  return { Authorization: `Firebase ${b64({ alg: 'none', typ: 'JWT' })}.${b64({ iss: `https://securetoken.google.com/${project}`, aud: project, sub: uid, user_id: uid, iat: now, exp: now + 3600, auth_time: now, firebase: { sign_in_provider: 'custom', identities: {} } })}.` };
};
async function call(uid, url, init = {}) {
  const r = await fetch(url, { ...init, headers: { ...auth(uid), ...(init.headers ?? {}) } });
  const text = await r.text();
  if (r.ok) return true;
  if (r.status === 403 || r.status === 401) return false;
  throw new Error(`${init.method ?? 'GET'} ${url} → ${r.status} ${text.slice(0, 200)}`);
}
const file = (p) => `${base}/${encodeURIComponent(p)}`;
const meta = (uid, p) => call(uid, file(p)); // getDownloadURL / getMetadata
const read = (uid, p) => call(uid, `${file(p)}?alt=media`);
const list = (uid, p) => call(uid, `${base}?prefix=${encodeURIComponent(p)}&delimiter=%2F`);
const del = (uid, p) => call(uid, file(p), { method: 'DELETE' });
const put = (uid, p, bytes = 10) => call(uid, `${base}?name=${encodeURIComponent(p)}`, {
  method: 'POST', headers: { 'Content-Type': 'application/octet-stream' }, body: Buffer.alloc(bytes, 1),
});
let bad = 0, n = 0;
const check = async (want, name, p) => {
  n++;
  let got;
  try { got = await p; } catch (e) { got = `ERROR ${e.message}`; }
  if (got !== want) bad++;
  console.log(`${got === want ? 'ok  ' : 'FAIL'} ${want ? 'allow' : 'deny '} ${name}${got === want ? '' : `  (got ${got})`}`);
};
const yes = (name, p) => check(true, name, p);
const no = (name, p) => check(false, name, p);

const R = 'rahimUid1', K = 'karimUid2', S = 'sumonUid3';
const pair = `chat_media/${K}_${R}`, group = 'chat_media/GrpAutoId123';

console.log('— owners —');
await yes('send a photo in a 1-1 chat', put(R, `${pair}/1_a.jpg`));
await yes('get its link', meta(R, `${pair}/1_a.jpg`));
await yes('the friend opens it', read(K, `${pair}/1_a.jpg`));
await yes('the friend sends a voice message', put(K, `${pair}/2_voice.m4a`));
await yes('send a file in a group', put(R, `${group}/1_b.pdf`));
await yes('group file, exact address', read(K, `${group}/1_b.pdf`));
for (const p of [`profile_photos/${R}.jpg`, `backups/${R}/backup.json`, 'group_photos/GrpAutoId123.jpg']) {
  await yes(`save ${p}`, put(R, p));
  await yes(`replace ${p}`, put(R, p));
  await yes(`open own ${p}`, read(R, p));
}
for (const p of [`notes_images/${R}_1.jpg`, `notes_images/${R}_1_77.jpg`, `notes_audio/${R}_1.m4a`]) {
  await yes(`save ${p}`, put(R, p));
  await yes(`link of ${p}`, meta(R, p));
}
await yes("see another's profile photo", read(S, `profile_photos/${R}.jpg`));

console.log('\n— outsiders —');
for (const [who, uid] of [['stranger', S], ['signed-out', null]]) {
  for (const p of [`${pair}/1_a.jpg`, `backups/${R}/backup.json`, `notes_images/${R}_1.jpg`, `notes_audio/${R}_1.m4a`]) {
    await no(`${who} opens ${p}`, read(uid, p));
    await no(`${who} gets the link of ${p}`, meta(uid, p));
    await no(`${who} replaces ${p}`, put(uid, p));
    await no(`${who} deletes ${p}`, del(uid, p));
  }
  for (const p of ['', 'chat_media/', `${pair}/`, `${group}/`, 'backups/', `backups/${R}/`, 'notes_images/', 'notes_audio/', 'profile_photos/', 'group_photos/']) {
    await no(`${who} lists "${p}"`, list(uid, p));
  }
  await no(`${who} adds a file to the chat`, put(uid, `${pair}/9_x.jpg`));
  await no(`${who} replaces a profile photo`, put(uid, `profile_photos/${R}.jpg`));
  await no(`${who} uploads somewhere else`, put(uid, 'other/x.bin'));
}
await no('signed-out opens a profile photo', read(null, `profile_photos/${R}.jpg`));
await no('signed-out opens a group file', read(null, `${group}/1_b.pdf`));

console.log('\n— limits —');
await no('member replaces a sent file', put(K, `${pair}/1_a.jpg`));
await no('member deletes a sent file', del(K, `${pair}/1_a.jpg`));
await no('profile photo above 10 MB', put(R, `profile_photos/${R}.jpg`, 11 * 1024 * 1024));
await yes('21 MB PDF in a chat', put(R, `${pair}/3_book.pdf`, 21 * 1024 * 1024));

console.log(`\n${n - bad}/${n} passed`);
process.exit(bad ? 1 : 0);
