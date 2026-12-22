// চ্যাটের সার্ভার নিয়ম পরীক্ষা (docs/firestore.rules) — শুধু এই কম্পিউটারের নকল সার্ভারে, আসল ডাটা ছোঁয় না।
// চালানো: npx firebase-tools@14.27.0 emulators:exec --only firestore --project demo-studymate "node rules_test/chat_rules.mjs"
const host = process.env.FIRESTORE_EMULATOR_HOST;
if (!host) throw new Error('Run this through "firebase emulators:exec"');
const project = 'demo-studymate';
const root = `projects/${project}/databases/(default)/documents`;
const base = `http://${host}/v1/${root}`;

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
const token = (uid) => {
  if (uid === 'owner') return 'owner'; // নিয়ম ছাড়া (সার্ভারের নিজের মতো)
  const now = Math.floor(Date.now() / 1000);
  return `${b64({ alg: 'none', typ: 'JWT' })}.${b64({ iss: `https://securetoken.google.com/${project}`, aud: project, sub: uid, user_id: uid, iat: now, exp: now + 3600, auth_time: now, firebase: { sign_in_provider: 'custom', identities: {} } })}.`;
};
const val = (v) =>
  v === null ? { nullValue: null }
  : typeof v === 'boolean' ? { booleanValue: v }
  : typeof v === 'number' ? { integerValue: String(v) }
  : typeof v === 'string' ? { stringValue: v }
  : Array.isArray(v) ? { arrayValue: { values: v.map(val) } }
  : { mapValue: { fields: fields(v) } };
const fields = (o) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, val(v)]));

async function call(uid, url, method = 'GET', body) {
  const r = await fetch(url, {
    method,
    headers: { 'Content-Type': 'application/json', ...(uid ? { Authorization: `Bearer ${token(uid)}` } : {}) },
    body: body && JSON.stringify(body),
  });
  const text = await r.text();
  if (r.ok || r.status === 404) return true;
  if (r.status === 403) return false;
  throw new Error(`${method} ${url} → ${r.status} ${text}`);
}
const get = (uid, path) => call(uid, `${base}/${path}`);
const commit = (uid, writes) => call(uid, `${base}:commit`, 'POST', { writes });
const create = (uid, path, data) =>
  commit(uid, [{ update: { name: `${root}/${path}`, fields: fields(data) }, currentDocument: { exists: false } }]);
const put = (path, data) => commit('owner', [{ update: { name: `${root}/${path}`, fields: fields(data) } }]);
const del = (uid, path) => commit(uid, [{ delete: `${root}/${path}` }]);
// data-র ভেতরের ঘর "a.b" আকারে mask-এ দেওয়া হয়; mask-এ আছে কিন্তু data-য় নেই = মুছে ফেলা
const update = (uid, path, data, mask, transforms) =>
  commit(uid, [{
    update: { name: `${root}/${path}`, fields: fields(data) },
    updateMask: { fieldPaths: mask ?? Object.keys(data) },
    ...(transforms ? { updateTransforms: transforms } : {}),
    currentDocument: { exists: true },
  }]);
const union = (f, ...v) => ({ fieldPath: f, appendMissingElements: { values: v.map(val) } });
const remove = (f, ...v) => ({ fieldPath: f, removeAllFromArray: { values: v.map(val) } });
const query = (uid, parent, structuredQuery) => call(uid, `${base}${parent ? '/' + parent : ''}:runQuery`, 'POST', { structuredQuery });
const myChats = (uid, who) => query(uid, '', {
  from: [{ collectionId: 'chats' }],
  where: { fieldFilter: { field: { fieldPath: 'participants' }, op: 'ARRAY_CONTAINS', value: val(who) } },
});
const lastMessages = (uid, chat) => query(uid, `chats/${chat}`, {
  from: [{ collectionId: 'messages' }], orderBy: [{ field: { fieldPath: 'timestamp' }, direction: 'DESCENDING' }], limit: 30,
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

// রহিম ও করিমের চ্যাট; সুমন বাইরের লোক
const R = 'rahimUid1', K = 'karimUid2', S = 'sumonUid3', A = 'asifUid4';
const pair = `${K}_${R}`, group = 'GrpAutoId123';
await put(`chats/${pair}`, { participants: [R, K], isGroup: false, unreadCount: { [R]: 0, [K]: 0 }, lastMessage: 'hi' });
await put(`chats/${pair}/messages/m1`, { senderId: R, content: 'secret', type: 'text', timestamp: 1, reactions: { [K]: '👍' } });
await put(`chats/${group}`, { participants: [R, K, A], admins: [R], createdBy: R, isGroup: true, groupName: 'G', unreadCount: {} });
await put(`chats/${group}/messages/g1`, { senderId: K, content: 'group secret', type: 'poll', timestamp: 1 });
await put(`chats/${K}_${A}`, { pinnedBy: { [K]: true } }); // পুরনো অসম্পূর্ণ চ্যাট (participants নেই)
await put('chats/LastOne', { participants: [R], admins: [R], createdBy: R, isGroup: true });
await put('conversations/c1', { a: 1 });

console.log('\n— outsiders —');
for (const [who, uid] of [['stranger', S], ['signed-out', null]]) {
  await no(`${who} opens a 1-1 chat`, get(uid, `chats/${pair}`));
  await no(`${who} reads one message`, get(uid, `chats/${pair}/messages/m1`));
  await no(`${who} lists messages`, lastMessages(uid, pair));
  await no(`${who} lists group messages`, lastMessages(uid, group));
  await no(`${who} opens a group`, get(uid, `chats/${group}`));
  await no(`${who} searches chats of someone else`, myChats(uid, R));
  await no(`${who} lists every chat`, query(uid, '', { from: [{ collectionId: 'chats' }] }));
  await no(`${who} searches messages of all chats`, query(uid, '', { from: [{ collectionId: 'messages', allDescendants: true }] }));
  await no(`${who} writes a message`, create(uid, `chats/${pair}/messages/x_${who}`, { senderId: uid ?? 'x', content: 'x' }));
  await no(`${who} edits a message`, update(uid, `chats/${pair}/messages/m1`, { content: 'x' }));
  await no(`${who} deletes a message`, del(uid, `chats/${pair}/messages/m1`));
  await no(`${who} deletes a chat`, del(uid, `chats/${pair}`));
  await no(`${who} joins a group alone`, update(uid, `chats/${group}`, {}, [], [union('participants', uid ?? 'x')]));
  await no(`${who} joins a 1-1 chat`, update(uid, `chats/${pair}`, {}, [], [union('participants', uid ?? 'x')]));
}
await no('stranger creates a chat in the name of two others', create(S, `chats/${A}_${R}`, { participants: [A, R], isGroup: false }));
await no('stranger puts themself in the chat of two others', create(S, `chats/${A}_${R}`, { participants: [A, S], isGroup: false }));
await no('group with a 1-1 id', create(S, `chats/${A}_${R}`, { participants: [S], admins: [S], createdBy: S, isGroup: true }));
await no('old "conversations" collection', get(R, 'conversations/c1'));

console.log('\n— one-to-one, members —');
await yes('open chat', get(R, `chats/${pair}`));
await yes('own chat list', myChats(R, R));
await yes('messages', lastMessages(K, pair));
await yes('media search', query(K, `chats/${pair}`, { from: [{ collectionId: 'messages' }], where: { fieldFilter: { field: { fieldPath: 'type' }, op: 'IN', value: val(['image', 'file', 'audio']) } }, limit: 400 }));
await yes('look for a chat that does not exist yet', get(S, `chats/${S}_${R}`));
await yes('messages of a chat that does not exist yet', lastMessages(S, `${R}_${S}`));
await yes('start a new chat', create(S, `chats/${R}_${S}`, { participants: [S, R], isGroup: false, unreadCount: { [S]: 0, [R]: 0 } }));
await yes('send', create(R, `chats/${pair}/messages/m2`, { senderId: R, senderName: 'R', content: 'x', type: 'text', timestamp: 2 }));
await no('send in the name of the other', create(R, `chats/${pair}/messages/m3`, { senderId: K, content: 'x' }));
await yes('last message + unread + typing', update(R, `chats/${pair}`, { lastMessage: 'x', lastSenderId: R, lastRead: { [R]: 5 } }, ['lastMessage', 'lastSenderId', `lastRead.${R}`, `typing.${R}`], [{ fieldPath: `unreadCount.${K}`, increment: { integerValue: '1' } }]));
await yes('nickname, theme, pin, block, mute, archive', update(K, `chats/${pair}`, { nicknames: { [R]: 'n' }, theme: 't', pinnedBy: { [K]: true }, blocked: { [K]: true }, notifMutedBy: { [K]: true }, archivedBy: { [K]: 1 } }));
await yes('edit own message', update(R, `chats/${pair}/messages/m1`, { content: 'y', isEdited: true }));
await yes('mark own message deleted', update(R, `chats/${pair}/messages/m2`, { content: 'deleted', isDeleted: true }));
await no("change the other's message", update(K, `chats/${pair}/messages/m1`, { content: 'z' }));
await no('change who sent it', update(R, `chats/${pair}/messages/m1`, { senderId: K }));
await yes('react', update(R, `chats/${pair}/messages/m1`, { reactions: { [R]: '❤️' } }, [`reactions.${R}`]));
await yes('take reaction back', update(K, `chats/${pair}/messages/m1`, {}, [`reactions.${K}`]));
await no('react in the name of the other', update(R, `chats/${pair}/messages/m1`, { reactions: { [K]: '😂' } }, [`reactions.${K}`]));
await no('add a third person', update(R, `chats/${pair}`, {}, [], [union('participants', S)]));
await no('delete the chat', del(R, `chats/${pair}`));
await yes('old chat without a member list: open', get(A, `chats/${K}_${A}`));
await yes('old chat without a member list: use', update(A, `chats/${K}_${A}`, { theme: 't' }));

console.log('\n— group —');
await yes('create', create(S, 'chats/NewGroup9', { participants: [S, R], admins: [S], createdBy: S, isGroup: true, groupName: 'N', unreadCount: { [S]: 0, [R]: 0 }, lastMessageSenderId: 'system' }));
await no('create with someone else as creator', create(S, 'chats/NewGroup8', { participants: [S, R], admins: [S], createdBy: R, isGroup: true }));
await yes('first system message', create(S, 'chats/NewGroup9/messages/s', { senderId: 'system', content: 'created', timestamp: 1 }));
await yes('member reads', lastMessages(A, group));
await yes('member list of chats', myChats(A, A));
await yes('member sends', create(A, `chats/${group}/messages/g2`, { senderId: A, content: 'x' }));
await yes('member votes', update(A, `chats/${group}/messages/g1`, { votes: { [A]: 1 } }, [`votes.${A}`]));
await yes('member changes theme', update(A, `chats/${group}`, { theme: 't' }));
await no('member renames', update(A, `chats/${group}`, { groupName: 'H' }));
await no('member makes self admin', update(A, `chats/${group}`, {}, [], [union('admins', A)]));
await no('member removes another', update(A, `chats/${group}`, {}, [], [remove('participants', K)]));
await no('member adds another', update(A, `chats/${group}`, {}, [], [union('participants', S)]));
await no('member deletes group', del(A, `chats/${group}`));
await yes('admin renames, photo, goal', update(R, `chats/${group}`, { groupName: 'H', groupPhotoUrl: 'u', weeklyGoalMinutes: 60 }));
await yes('admin adds', update(R, `chats/${group}`, { unreadCount: { [S]: 0 } }, [`unreadCount.${S}`], [union('participants', S)]));
await yes('added person reads', lastMessages(S, group));
await yes('admin removes', update(R, `chats/${group}`, {}, [`unreadCount.${S}`], [remove('participants', S), remove('admins', S)]));
await no('removed person reads', lastMessages(S, group));
await yes('member leaves', update(A, `chats/${group}`, {}, [`unreadCount.${A}`], [remove('participants', A), remove('admins', A)]));
await no('person who left reads', get(A, `chats/${group}`));
await yes('admin makes admin', update(R, `chats/${group}`, {}, [], [union('admins', K)]));
await yes('admin leaves', update(R, `chats/${group}`, {}, [`unreadCount.${R}`], [remove('participants', R), remove('admins', R)]));
await yes('last member deletes the group', del(R, 'chats/LastOne'));

console.log(`\n${n - bad}/${n} passed`);
process.exit(bad ? 1 : 0);
