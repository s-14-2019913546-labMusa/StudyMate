// Study Chat: নতুন মেসেজ এলে চ্যাটের অন্যদের ফোনে নোটিফিকেশন (অ্যাপ বন্ধ থাকলেও)।
// বিনা খরচের সীমার মধ্যে চলে (মাসে ২০ লক্ষ বার পর্যন্ত ফ্রি)।
const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { setGlobalOptions } = require("firebase-functions/v2");
const admin = require("firebase-admin");

admin.initializeApp();
// একসাথে বেশি চালু না হয় — খরচের ঝুঁকি কমাতে
// Firestore ডাটাবেস asia-southeast1 (সিঙ্গাপুর)-এ, তাই ফাংশনও সেখানে
setGlobalOptions({ region: "asia-southeast1", maxInstances: 3 });

function preview(msg) {
  switch (msg.type) {
    case "image": return "📷 ছবি";
    case "file": return "📄 " + (msg.fileName || "ফাইল");
    case "audio": return "🎤 ভয়েস মেসেজ";
    case "sticker": return msg.content || "স্টিকার";
    case "poll": return "📊 " + ((msg.poll && msg.poll.question) || "ভোট");
    default: {
      const t = String(msg.content || "");
      return t.length > 120 ? t.slice(0, 117) + "…" : t;
    }
  }
}

exports.notifyStudyChat = onDocumentCreated("chats/{chatId}/messages/{msgId}", async (event) => {
  const msg = event.data && event.data.data();
  if (!msg || msg.senderId === "system") return;
  const chatId = event.params.chatId;

  const chatSnap = await admin.firestore().doc(`chats/${chatId}`).get();
  const chat = chatSnap.data() || {};
  const participants = (chat.participants || []).filter((p) => p !== msg.senderId);
  const mutedBy = chat.notifMutedBy || {};
  const blocked = chat.blocked || {};
  const isGroup = chat.isGroup === true;
  // ১-১ চ্যাটে যে কেউ ব্লক করলে নোটিফিকেশন নয়
  if (!isGroup && Object.values(blocked).some((v) => v === true)) return;

  const targets = participants.filter((p) => mutedBy[p] !== true);
  if (targets.length === 0) return;

  const userDocs = await Promise.all(targets.map((uid) => admin.firestore().doc(`users/${uid}`).get()));
  const tokens = [];
  const owner = [];
  userDocs.forEach((d) => {
    const t = d.exists && d.get("fcmToken");
    if (t) { tokens.push(t); owner.push(d.id); }
  });
  if (tokens.length === 0) return;

  const sender = msg.senderName || "Study Buddy";
  const title = isGroup ? `${chat.groupName || "গ্রুপ"} · ${sender}` : sender;
  const res = await admin.messaging().sendEachForMulticast({
    tokens,
    notification: { title, body: preview(msg) },
    data: {
      type: "chat",
      chatId,
      isGroup: String(isGroup),
      senderId: String(msg.senderId || ""),
      chatName: isGroup ? String(chat.groupName || "Group") : String(sender),
    },
    android: {
      priority: "high",
      collapseKey: chatId,
      notification: { channelId: "study_chat", tag: chatId, sound: "default" },
    },
  });

  // পুরনো/বাতিল টোকেন মুছে ফেলা
  const cleanup = [];
  res.responses.forEach((r, i) => {
    const code = r.error && r.error.code;
    if (code === "messaging/registration-token-not-registered" || code === "messaging/invalid-registration-token") {
      cleanup.push(admin.firestore().doc(`users/${owner[i]}`).update({ fcmToken: admin.firestore.FieldValue.delete() }));
    }
  });
  await Promise.all(cleanup);
});
