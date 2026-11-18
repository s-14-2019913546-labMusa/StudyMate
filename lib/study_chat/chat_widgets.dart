import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../language_manager.dart';

// =================== সোয়াইপ করে Reply ===================

/// মেসেজ ডানে (অন্যের) বা বামে (নিজের) টানলে Reply। ছেড়ে দিলে আগের জায়গায় ফেরে।
class SwipeToReply extends StatefulWidget {
  final Widget child;
  final bool isMe;
  final VoidCallback onReply;
  const SwipeToReply({super.key, required this.child, required this.isMe, required this.onReply});

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply> with SingleTickerProviderStateMixin {
  double _dx = 0;
  bool _fired = false;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))
    ..addListener(() => setState(() => _dx = _from * (1 - _back.value)));
  double _from = 0;
  static const _trigger = 56.0;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dir = widget.isMe ? -1.0 : 1.0;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (d) {
        final next = (_dx + d.delta.dx).clamp(dir < 0 ? -90.0 : 0.0, dir < 0 ? 0.0 : 90.0);
        setState(() => _dx = next);
        if (!_fired && _dx.abs() >= _trigger) {
          _fired = true;
          HapticFeedback.lightImpact();
        }
      },
      onHorizontalDragEnd: (_) {
        if (_fired) widget.onReply();
        _fired = false;
        _from = _dx;
        _back.forward(from: 0);
      },
      child: Stack(
        alignment: widget.isMe ? Alignment.centerRight : Alignment.centerLeft,
        children: [
          if (_dx.abs() > 8)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Opacity(
                opacity: (_dx.abs() / _trigger).clamp(0, 1),
                child: Icon(Icons.reply_rounded, color: Theme.of(context).colorScheme.primary),
              ),
            ),
          Transform.translate(offset: Offset(_dx, 0), child: widget.child),
        ],
      ),
    );
  }
}

// =================== লিংক ===================

final RegExp urlRegex = RegExp(r'(https?:\/\/[^\s]+|www\.[^\s]+)', caseSensitive: false);

/// লেখার ভেতরের লিংক চাপা যায় এমন করে দেখায়
List<InlineSpan> linkifySpans(String text, TextStyle style, TextStyle linkStyle) {
  final spans = <InlineSpan>[];
  var i = 0;
  for (final m in urlRegex.allMatches(text)) {
    if (m.start > i) spans.add(TextSpan(text: text.substring(i, m.start), style: style));
    final url = m.group(0)!;
    spans.add(TextSpan(
      text: url,
      style: linkStyle,
      recognizer: TapGestureRecognizer()..onTap = () => openUrl(url),
    ));
    i = m.end;
  }
  if (i < text.length) spans.add(TextSpan(text: text.substring(i), style: style));
  return spans;
}

Future<void> openUrl(String url) async {
  final u = url.startsWith('http') ? url : 'https://$url';
  await launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);
}

/// লিংকের ছোট কার্ড: শিরোনাম, বিবরণ, ছবি (পাতার og: ট্যাগ থেকে, ফোনেই আনা হয়)
class LinkPreview extends StatelessWidget {
  final String url;
  final Color textColor;
  const LinkPreview({super.key, required this.url, required this.textColor});

  static final Map<String, Future<Map<String, String>?>> _cache = {};

  static Future<Map<String, String>?> _load(String raw) {
    return _cache[raw] ??= () async {
      try {
        final u = raw.startsWith('http') ? raw : 'https://$raw';
        final res = await http.get(Uri.parse(u), headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 14) StudyMate'}).timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) return null;
        final body = utf8.decode(res.bodyBytes.length > 300000 ? res.bodyBytes.sublist(0, 300000) : res.bodyBytes, allowMalformed: true);
        String? meta(String prop) {
          final a = RegExp('<meta[^>]+(?:property|name)=["\']$prop["\'][^>]*content=["\']([^"\']+)["\']', caseSensitive: false).firstMatch(body);
          final b = RegExp('<meta[^>]+content=["\']([^"\']+)["\'][^>]*(?:property|name)=["\']$prop["\']', caseSensitive: false).firstMatch(body);
          return (a ?? b)?.group(1);
        }

        final title = meta('og:title') ?? RegExp(r'<title[^>]*>([^<]{1,200})</title>', caseSensitive: false).firstMatch(body)?.group(1);
        if (title == null) return null;
        var image = meta('og:image') ?? '';
        if (image.startsWith('/')) image = '${Uri.parse(u).origin}$image';
        return {
          'title': _unescape(title.trim()),
          'desc': _unescape((meta('og:description') ?? meta('description') ?? '').trim()),
          'image': image,
          'host': Uri.parse(u).host.replaceFirst('www.', ''),
        };
      } catch (_) {
        return null;
      }
    }();
  }

  static String _unescape(String s) =>
      s.replaceAll('&amp;', '&').replaceAll('&quot;', '"').replaceAll('&#39;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>');

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, String>?>(
      future: _load(url),
      builder: (context, snap) {
        final d = snap.data;
        if (d == null) return const SizedBox.shrink();
        return GestureDetector(
          onTap: () => openUrl(url),
          child: Container(
            margin: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(10),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (d['image']!.isNotEmpty)
                  CachedNetworkImage(
                    imageUrl: d['image']!,
                    height: 120,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => const SizedBox.shrink(),
                  ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d['title']!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: textColor, fontWeight: FontWeight.bold, fontSize: 13)),
                      if (d['desc']!.isNotEmpty)
                        Text(d['desc']!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: textColor.withValues(alpha: 0.8), fontSize: 12)),
                      const SizedBox(height: 2),
                      Text(d['host']!, style: TextStyle(color: textColor.withValues(alpha: 0.6), fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// =================== ভয়েস মেসেজ বাজানো ===================

class AudioMessage extends StatefulWidget {
  final String url;
  final int durationMs;
  final Color color;
  const AudioMessage({super.key, required this.url, required this.durationMs, required this.color});

  @override
  State<AudioMessage> createState() => _AudioMessageState();
}

class _AudioMessageState extends State<AudioMessage> {
  final AudioPlayer _p = AudioPlayer();
  Duration _pos = Duration.zero;
  Duration? _dur;
  bool _playing = false;
  bool _loading = false;
  final _subs = <StreamSubscription>[];

  @override
  void initState() {
    super.initState();
    _subs.add(_p.onPositionChanged.listen((d) => mounted ? setState(() => _pos = d) : null));
    _subs.add(_p.onDurationChanged.listen((d) => mounted ? setState(() => _dur = d) : null));
    _subs.add(_p.onPlayerStateChanged.listen((s) {
      if (!mounted) return;
      setState(() {
        _playing = s == PlayerState.playing;
        if (s == PlayerState.completed) _pos = Duration.zero;
        if (s == PlayerState.playing) _loading = false;
      });
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _p.dispose();
    super.dispose();
  }

  String _fmt(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Future<void> _toggle() async {
    if (_playing) {
      await _p.pause();
    } else {
      setState(() => _loading = true);
      if (_pos > Duration.zero) {
        await _p.resume();
      } else {
        await _p.play(UrlSource(widget.url));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _dur ?? Duration(milliseconds: widget.durationMs);
    final v = total.inMilliseconds == 0 ? 0.0 : (_pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    return SizedBox(
      width: 220,
      child: Row(
        children: [
          IconButton(
            onPressed: _toggle,
            icon: _loading
                ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: widget.color))
                : Icon(_playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded, color: widget.color, size: 34),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape: SliderComponentShape.noOverlay,
                    activeTrackColor: widget.color,
                    inactiveTrackColor: widget.color.withValues(alpha: 0.3),
                    thumbColor: widget.color,
                  ),
                  child: Slider(
                    value: v,
                    onChanged: total.inMilliseconds == 0 ? null : (x) => _p.seek(Duration(milliseconds: (x * total.inMilliseconds).round())),
                  ),
                ),
                Text('🎤 ${_fmt(_playing || _pos > Duration.zero ? _pos : total)}', style: TextStyle(color: widget.color, fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =================== স্টিকার ===================

/// বিনা খরচে, ফোনেই: বড় ইমোজি আর পড়াশোনার কথার স্টিকার
const List<String> chatStickers = [
  '👍', '❤️', '😂', '🔥', '💪', '🎯', '📚', '✅', '☕', '😴', '🙏', '👏', '🤝', '🧠', '⏰', '🎉',
  '📖 পড়ছি', '✅ শেষ!', '☕ ব্রেক', '🔥 চলো পড়ি', '💪 পারবো', '🎯 টার্গেট', '😴 ঘুম পাচ্ছে', '🙏 দোয়া করো',
  '👏 দারুণ', '🤝 একসাথে পড়ি', '⏰ সময় নাই', '🧠 মাথা কাজ করছে না', '📝 নোট দাও', '❓ বুঝিনি', '🏆 পাস করবই', '🌙 শুভ রাত্রি',
];

bool isEmojiOnly(String s) => !RegExp(r'[A-Za-z0-9ঀ-৿]').hasMatch(s) && s.runes.length <= 3;

class StickerView extends StatelessWidget {
  final String sticker;
  const StickerView({super.key, required this.sticker});

  @override
  Widget build(BuildContext context) {
    if (isEmojiOnly(sticker)) return Text(sticker, style: const TextStyle(fontSize: 64));
    final colors = [Colors.indigo, Colors.teal, Colors.deepOrange, Colors.pink, Colors.purple, Colors.green];
    final c = colors[sticker.hashCode.abs() % colors.length];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [c.shade400, c.shade700]),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: c.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 3))],
      ),
      child: Text(sticker, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
    );
  }
}

Future<String?> pickSticker(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(trx('Stickers', 'স্টিকার'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final s in chatStickers)
                      InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => Navigator.pop(ctx, s),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: isEmojiOnly(s)
                              ? Text(s, style: const TextStyle(fontSize: 34))
                              : Chip(label: Text(s, style: const TextStyle(fontWeight: FontWeight.w600))),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// =================== ভোট (Poll) ===================

/// প্রশ্ন আর ২–৬টা উত্তর লিখে ভোট বানানো। {question, options} ফেরত দেয়।
Future<Map<String, dynamic>?> createPoll(BuildContext context) {
  final q = TextEditingController();
  final opts = [TextEditingController(), TextEditingController()];
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.of(ctx).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(trx('Create a poll', 'ভোট বানান'), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              TextField(
                controller: q,
                decoration: InputDecoration(labelText: trx('Question', 'প্রশ্ন'), border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < opts.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    controller: opts[i],
                    decoration: InputDecoration(
                      labelText: trx('Option ${i + 1}', 'উত্তর ${LanguageManager.toBnDigits('${i + 1}')}'),
                      border: const OutlineInputBorder(),
                      suffixIcon: opts.length > 2
                          ? IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => set(() => opts.removeAt(i)))
                          : null,
                    ),
                  ),
                ),
              if (opts.length < 6)
                TextButton.icon(
                  onPressed: () => set(() => opts.add(TextEditingController())),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(trx('Add option', 'উত্তর যোগ')),
                ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () {
                  final options = opts.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();
                  if (q.text.trim().isEmpty || options.length < 2) return;
                  Navigator.pop(ctx, {'question': q.text.trim(), 'options': options});
                },
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                child: Text(trx('Send poll', 'ভোট পাঠান')),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class PollMessage extends StatelessWidget {
  final Map<String, dynamic> data;
  final String chatId;
  final String messageId;
  final Color textColor;
  const PollMessage({super.key, required this.data, required this.chatId, required this.messageId, required this.textColor});

  @override
  Widget build(BuildContext context) {
    final poll = Map<String, dynamic>.from(data['poll'] as Map? ?? {});
    final options = List<String>.from(poll['options'] ?? []);
    final votes = Map<String, dynamic>.from(data['votes'] as Map? ?? {});
    final me = FirebaseAuth.instance.currentUser?.uid;
    final mine = votes[me] as int?;
    final counts = List<int>.filled(options.length, 0);
    votes.forEach((_, v) {
      if (v is int && v >= 0 && v < counts.length) counts[v]++;
    });
    final total = votes.length;
    String n(int x) => LanguageManager().isBengali ? LanguageManager.toBnDigits('$x') : '$x';

    return SizedBox(
      width: 240,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('📊 ${poll['question'] ?? ''}', style: TextStyle(color: textColor, fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 8),
          for (var i = 0; i < options.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  final ref = FirebaseFirestore.instance.collection('chats').doc(chatId).collection('messages').doc(messageId);
                  ref.update({'votes.$me': mine == i ? FieldValue.delete() : i});
                },
                child: Stack(
                  children: [
                    Container(
                      height: 38,
                      decoration: BoxDecoration(
                        border: Border.all(color: textColor.withValues(alpha: mine == i ? 0.9 : 0.35), width: mine == i ? 2 : 1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    Positioned.fill(
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: total == 0 ? 0 : counts[i] / total,
                        child: Container(
                          decoration: BoxDecoration(color: textColor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          children: [
                            if (mine == i) Icon(Icons.check_circle_rounded, size: 16, color: textColor),
                            if (mine == i) const SizedBox(width: 6),
                            Expanded(child: Text(options[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: textColor))),
                            Text(n(counts[i]), style: TextStyle(color: textColor, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Text(trx('${n(total)} votes · tap to vote', '${n(total)} ভোট · ভোট দিতে চাপুন'), style: TextStyle(color: textColor.withValues(alpha: 0.7), fontSize: 11)),
        ],
      ),
    );
  }
}
