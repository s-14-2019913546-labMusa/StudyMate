import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../language_manager.dart';
import '../user_profile_cache.dart';
import 'chat_core.dart';
import 'chat_widgets.dart';

/// আমার সব চ্যাট (নাম সহ), নতুনটা আগে — ফরোয়ার্ডের জন্য
Future<List<({String id, String name, bool group})>> myChats() async {
  final uid = FirebaseAuth.instance.currentUser!.uid;
  final snap = await FirebaseFirestore.instance.collection('chats').where('participants', arrayContains: uid).get();
  final docs = snap.docs.toList()
    ..sort((a, b) {
      final ta = (a.data()['lastMessageTimestamp'] as Timestamp?)?.millisecondsSinceEpoch ?? 0;
      final tb = (b.data()['lastMessageTimestamp'] as Timestamp?)?.millisecondsSinceEpoch ?? 0;
      return tb.compareTo(ta);
    });
  final out = <({String id, String name, bool group})>[];
  for (final d in docs) {
    final m = d.data();
    if (m['isGroup'] == true) {
      out.add((id: d.id, name: (m['groupName'] ?? 'Group').toString(), group: true));
    } else {
      final other = List<String>.from(m['participants'] ?? []).firstWhere((p) => p != uid, orElse: () => '');
      if (other.isEmpty) continue;
      final p = await UserProfileCache.get(other);
      out.add((id: d.id, name: (p['displayName'] ?? 'Study Buddy').toString(), group: false));
    }
  }
  return out;
}

// =================== ফরোয়ার্ড ===================

class ForwardScreen extends StatefulWidget {
  final Map<String, dynamic> message;
  final String fromChatId;
  const ForwardScreen({super.key, required this.message, required this.fromChatId});

  @override
  State<ForwardScreen> createState() => _ForwardScreenState();
}

class _ForwardScreenState extends State<ForwardScreen> {
  final _picked = <String>{};
  late final Future<List<({String id, String name, bool group})>> _chats = myChats();
  bool _sending = false;

  Future<void> _send(List<({String id, String name, bool group})> all) async {
    setState(() => _sending = true);
    final m = widget.message;
    final keep = <String, dynamic>{
      for (final k in ['fileName', 'fileSize', 'durationMs']) if (m[k] != null) k: m[k],
      'forwarded': true,
    };
    try {
      for (final id in _picked) {
        await ChatCore.send(id, type: (m['type'] ?? 'text') as String, content: (m['content'] ?? '') as String, fields: keep);
      }
      if (!mounted) return;
      final n = _picked.length;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(trx('Forwarded to $n chat(s) ✓', '${LanguageManager.toBnDigits('$n')}টা চ্যাটে ফরোয়ার্ড হয়েছে ✓')),
          persist: false));
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(trx('Could not forward: $e', 'ফরোয়ার্ড হয়নি: $e'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    return Scaffold(
      appBar: AppBar(title: Text(trx('Forward to…', 'কাকে ফরোয়ার্ড করবেন?'))),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(ChatCore.preview((m['type'] ?? 'text') as String, (m['content'] ?? '') as String),
                maxLines: 3, overflow: TextOverflow.ellipsis),
          ),
          Expanded(
            child: FutureBuilder(
              future: _chats,
              builder: (context, snap) {
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final all = snap.data!.where((c) => c.id != widget.fromChatId).toList();
                if (all.isEmpty) return Center(child: Text(trx('No other chats yet.', 'আর কোনো চ্যাট নেই।')));
                return ListView(
                  children: [
                    for (final c in all)
                      CheckboxListTile(
                        value: _picked.contains(c.id),
                        onChanged: (v) => setState(() => v == true ? _picked.add(c.id) : _picked.remove(c.id)),
                        secondary: CircleAvatar(child: Icon(c.group ? Icons.groups_rounded : Icons.person_rounded)),
                        title: Text(c.name),
                      ),
                  ],
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                onPressed: _picked.isEmpty || _sending ? null : () async => _send(await _chats),
                style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
                icon: const Icon(Icons.send_rounded),
                label: Text(_picked.isEmpty
                    ? trx('Pick chats', 'চ্যাট বাছুন')
                    : trx('Send to ${_picked.length}', '${LanguageManager.toBnDigits('${_picked.length}')}টা চ্যাটে পাঠান')),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =================== চ্যাটের ভেতরে খোঁজা ===================

class ChatSearchScreen extends StatefulWidget {
  final String chatId;
  const ChatSearchScreen({super.key, required this.chatId});

  @override
  State<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends State<ChatSearchScreen> {
  // শেষ ১০০০টা মেসেজ একবার আনা হয়, খোঁজা হয় ফোনেই
  late final Future<List<Map<String, dynamic>>> _all = ChatCore.chatRef(widget.chatId)
      .collection('messages')
      .orderBy('timestamp', descending: true)
      .limit(1000)
      .get()
      .then((s) => s.docs.map((d) => d.data()).toList());
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          decoration: InputDecoration(hintText: trx('Search this chat…', 'এই চ্যাটে খুঁজুন…'), border: InputBorder.none),
          onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
        ),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _all,
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          if (_q.isEmpty) return Center(child: Text(trx('Type a word to search', 'খুঁজতে একটা শব্দ লিখুন')));
          final hits = snap.data!.where((m) {
            if (m['isDeleted'] == true) return false;
            final hay = '${m['content'] ?? ''} ${m['fileName'] ?? ''} ${(m['poll'] as Map?)?['question'] ?? ''}'.toLowerCase();
            return (m['type'] == 'text' || m['type'] == 'file' || m['type'] == 'poll') && hay.contains(_q);
          }).toList();
          if (hits.isEmpty) return Center(child: Text(trx('Nothing found', 'কিছু পাওয়া যায়নি')));
          return ListView.separated(
            itemCount: hits.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final m = hits[i];
              final t = (m['timestamp'] as Timestamp?)?.toDate();
              final text = m['type'] == 'file' ? '📄 ${m['fileName']}' : (m['type'] == 'poll' ? '📊 ${(m['poll'] as Map)['question']}' : (m['content'] ?? '').toString());
              final idx = text.toLowerCase().indexOf(_q);
              return ListTile(
                title: Text((m['senderName'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: idx < 0
                    ? Text(text)
                    : RichText(
                        text: TextSpan(style: TextStyle(color: scheme.onSurface, fontSize: 14), children: [
                          TextSpan(text: text.substring(0, idx)),
                          TextSpan(
                              text: text.substring(idx, idx + _q.length),
                              style: TextStyle(backgroundColor: scheme.primaryContainer, fontWeight: FontWeight.bold)),
                          TextSpan(text: text.substring(idx + _q.length)),
                        ]),
                      ),
                trailing: t == null ? null : Text(DateFormat('d MMM\nh:mm a').format(t), textAlign: TextAlign.end, style: const TextStyle(fontSize: 11)),
              );
            },
          );
        },
      ),
    );
  }
}

// =================== ছবি, ফাইল, ভয়েস, লিংক ===================

class ChatMediaScreen extends StatelessWidget {
  final String chatId;
  final String title;
  const ChatMediaScreen({super.key, required this.chatId, required this.title});

  @override
  Widget build(BuildContext context) {
    final msgs = ChatCore.chatRef(chatId).collection('messages');
    // ধরন ধরে আনা (একটা ক্ষেত্রেই শর্ত, তাই আলাদা index লাগে না); সাজানো হয় ফোনে
    final media = msgs.where('type', whereIn: ['image', 'file', 'audio']).limit(400).get();
    final texts = msgs.where('type', isEqualTo: 'text').limit(600).get();
    List<Map<String, dynamic>> sorted(QuerySnapshot<Map<String, dynamic>> s) => s.docs.map((d) => d.data()).where((m) => m['isDeleted'] != true).toList()
      ..sort((a, b) => ((b['timestamp'] as Timestamp?)?.millisecondsSinceEpoch ?? 0).compareTo((a['timestamp'] as Timestamp?)?.millisecondsSinceEpoch ?? 0));

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(trx('Media & files', 'ছবি ও ফাইল')),
          bottom: TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
            Tab(text: trx('Photos', 'ছবি')),
            Tab(text: trx('Files', 'ফাইল')),
            Tab(text: trx('Voice', 'ভয়েস')),
            Tab(text: trx('Links', 'লিংক')),
          ]),
        ),
        body: FutureBuilder(
          future: Future.wait([media, texts]),
          builder: (context, snap) {
            if (snap.hasError) return Center(child: Text('${snap.error}'));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final all = sorted(snap.data![0]);
            final photos = all.where((m) => m['type'] == 'image').toList();
            final files = all.where((m) => m['type'] == 'file').toList();
            final voice = all.where((m) => m['type'] == 'audio').toList();
            final links = <(String, Map<String, dynamic>)>[
              for (final m in sorted(snap.data![1]))
                for (final u in urlRegex.allMatches((m['content'] ?? '').toString())) (u.group(0)!, m),
            ];
            Widget empty() => Center(child: Text(trx('Nothing yet', 'এখনো কিছু নেই')));
            String when(Map<String, dynamic> m) {
              final t = (m['timestamp'] as Timestamp?)?.toDate();
              return t == null ? '' : '${m['senderName'] ?? ''} · ${DateFormat('d MMM yyyy').format(t)}';
            }

            return TabBarView(children: [
              photos.isEmpty
                  ? empty()
                  : GridView.builder(
                      padding: const EdgeInsets.all(4),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4),
                      itemCount: photos.length,
                      itemBuilder: (_, i) => GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => Scaffold(
                              backgroundColor: Colors.black,
                              appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
                              body: Center(child: InteractiveViewer(child: CachedNetworkImage(imageUrl: photos[i]['content']))),
                            ),
                          ),
                        ),
                        child: CachedNetworkImage(imageUrl: photos[i]['content'], fit: BoxFit.cover),
                      ),
                    ),
              files.isEmpty
                  ? empty()
                  : ListView(children: [
                      for (final m in files)
                        ListTile(
                          leading: const Icon(Icons.insert_drive_file_rounded),
                          title: Text((m['fileName'] ?? 'File').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(when(m)),
                          onTap: () => openUrl(m['content']),
                        ),
                    ]),
              voice.isEmpty
                  ? empty()
                  : ListView(padding: const EdgeInsets.all(8), children: [
                      for (final m in voice)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(when(m), style: const TextStyle(fontSize: 12)),
                              AudioMessage(url: m['content'], durationMs: (m['durationMs'] as num?)?.toInt() ?? 0, color: Theme.of(context).colorScheme.primary),
                            ]),
                          ),
                        ),
                    ]),
              links.isEmpty
                  ? empty()
                  : ListView(children: [
                      for (final (u, m) in links)
                        ListTile(
                          leading: const Icon(Icons.link_rounded),
                          title: Text(u, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(when(m)),
                          onTap: () => openUrl(u),
                        ),
                    ]),
            ]);
          },
        ),
      ),
    );
  }
}

// =================== রিপোর্ট ===================

/// কাউকে বা কোনো মেসেজ রিপোর্ট করা। `reports` collection-এ লেখা হয়, মালিক Firebase console থেকে দেখবেন।
Future<void> reportContent(BuildContext context, {required String chatId, String? messageId, String? reportedUid, String? text}) async {
  final reasons = [
    trx('Spam', 'স্প্যাম'),
    trx('Harassment or bullying', 'হয়রানি বা খারাপ ব্যবহার'),
    trx('Inappropriate content', 'অশালীন কিছু'),
    trx('Fake account', 'ভুয়া অ্যাকাউন্ট'),
    trx('Other', 'অন্য কিছু'),
  ];
  final reason = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(trx('Why are you reporting?', 'কেন রিপোর্ট করছেন?')),
      children: [for (final r in reasons) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, r), child: Text(r))],
    ),
  );
  if (reason == null) return;
  final u = FirebaseAuth.instance.currentUser!;
  try {
    await FirebaseFirestore.instance.collection('reports').add({
      'reporterId': u.uid,
      'chatId': chatId,
      if (messageId != null) 'messageId': messageId,
      if (reportedUid != null) 'reportedUid': reportedUid,
      if (text != null) 'text': text.length > 500 ? text.substring(0, 500) : text,
      'reason': reason,
      'createdAt': FieldValue.serverTimestamp(),
    });
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(trx('Thanks — the report was sent.', 'ধন্যবাদ, রিপোর্ট পাঠানো হয়েছে।')), persist: false));
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(trx('Could not send the report: $e', 'রিপোর্ট পাঠানো যায়নি: $e'))));
    }
  }
}
