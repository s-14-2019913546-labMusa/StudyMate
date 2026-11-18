import 'dart:async';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart' as fp;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'group_details_screen.dart';
import 'chat_profile_screen.dart';
import 'language_manager.dart';
import 'chat_theme_manager.dart';
import 'study_chat/chat_bubble_mode.dart';
import 'study_chat/chat_core.dart';
import 'study_chat/chat_pages.dart';
import 'study_chat/chat_widgets.dart';
import 'user_profile_cache.dart';
import 'widgets/avatar_image.dart';

class ChatScreen extends StatefulWidget {
  final String chatId;
  final String chatName;
  final String? receiverId; // For one-on-one chats
  final bool isGroupChat;

  const ChatScreen({
    super.key,
    required this.chatId,
    required this.chatName,
    this.receiverId,
    this.isGroupChat = false,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _messageController = TextEditingController();
  final User? _currentUser = FirebaseAuth.instance.currentUser;
  final ScrollController _scrollController = ScrollController();

  bool _isUploading = false;
  Map<String, dynamic>? _replyingToMessage;
  String? _editingMessageId;

  // Mentions State
  bool _isTypingMention = false;
  String _mentionQuery = '';
  List<Map<String, dynamic>> _groupMembers = [];

  // ---- দ্রুত লোডের জন্য: শুধু শেষের মেসেজগুলো, উপরে স্ক্রল করলে আরও ----
  static const int _pageSize = 30;
  int _limit = _pageSize;
  bool _hasMore = true;
  bool _loadingMore = false;
  late Stream<QuerySnapshot> _messagesStream;
  List<QueryDocumentSnapshot>? _lastDocs; // নতুন পাতা আসার সময় পুরনোগুলো দেখাতে থাকি (স্পিনার নয়)
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _chatSub;
  Map<String, dynamic> _chatData = {};
  Future<DocumentSnapshot>? _receiverFuture;
  bool _markingRead = false;

  // Study Chat: "লিখছে…", ভয়েস মেসেজ
  late final TypingNotifier _typing = TypingNotifier(widget.chatId);
  Timer? _typingTick;
  final AudioRecorder _recorder = AudioRecorder();
  bool _recording = false;
  DateTime? _recStart;
  Timer? _recTimer;
  bool _hasText = false;

  DocumentReference<Map<String, dynamic>> get _chatRef =>
      FirebaseFirestore.instance.collection('chats').doc(widget.chatId);

  @override
  void initState() {
    super.initState();
    _messagesStream = _buildMessagesStream();
    // চ্যাটের তথ্য (থিম, ব্লক, না-পড়া) একবারই শোনা হয়; এতে মেসেজের তালিকা আর নতুন করে লোড হয় না
    _chatSub = _chatRef.snapshots().listen((snap) {
      final d = snap.data() ?? {};
      if (!mounted) return;
      setState(() => _chatData = d);
      _markReadIfNeeded(d);
    }, onError: (e) => debugPrint('chat doc error: $e'));
    if (widget.receiverId != null) {
      _receiverFuture = FirebaseFirestore.instance.collection('users').doc(widget.receiverId).get();
    }
    // Ensure chat document exists for one-on-one chats
    if (!widget.isGroupChat && widget.receiverId != null) {
      _ensureChatDocumentExists();
    }

    if (widget.isGroupChat) {
      _fetchGroupMembers();
    }
    _messageController.addListener(_onTextChanged);
    _messageController.addListener(_onAnyText);
    _scrollController.addListener(_onScroll);
    ChatCore.openChatId = widget.chatId;
    ChatBubbleMode.setOpen(widget.chatId);
    ChatCore.markRead(widget.chatId);
    // অন্য কেউ "লিখছে" কিনা — ৭ সেকেন্ড পুরনো হলে লেখাটা সরাতে মাঝে মাঝে আবার আঁকা
    _typingTick = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted && (_chatData['typing'] as Map?)?.isNotEmpty == true) setState(() {});
    });
  }

  void _onAnyText() {
    final has = _messageController.text.trim().isNotEmpty;
    if (has != _hasText) setState(() => _hasText = has);
    if (_editingMessageId == null) _typing.onText(_messageController.text);
  }

  Stream<QuerySnapshot> _buildMessagesStream() => _chatRef
      .collection('messages')
      .orderBy('timestamp', descending: true)
      .limit(_limit)
      .snapshots();

  // তালিকা উল্টো (নতুন নিচে), তাই উপরে পৌঁছানো মানে maxScrollExtent
  void _onScroll() {
    if (!_scrollController.hasClients || !_hasMore || _loadingMore) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 300) {
      setState(() {
        _loadingMore = true;
        _limit += _pageSize;
        _messagesStream = _buildMessagesStream();
      });
    }
  }

  /// সত্যিই না-পড়া মেসেজ থাকলে তবেই সার্ভারে লেখা
  void _markReadIfNeeded(Map<String, dynamic> d) {
    final uid = _currentUser?.uid;
    if (uid == null || _markingRead) return;
    final unread = ((d['unreadCount'] as Map?)?[uid] as num?) ?? 0;
    // চ্যাট খোলা থাকা অবস্থায় নতুন মেসেজ এলে "দেখেছে" সময়ও এগিয়ে নিই
    final last = (d['lastMessageTimestamp'] as Timestamp?)?.toDate();
    final myRead = ((d['lastRead'] as Map?)?[uid] as Timestamp?)?.toDate();
    final newer = last != null && d['lastSenderId'] != uid && (myRead == null || myRead.isBefore(last));
    if (unread <= 0 && !newer) return;
    _markingRead = true;
    ChatCore.markRead(widget.chatId).whenComplete(() => _markingRead = false);
  }

  Future<void> _fetchGroupMembers() async {
    try {
      final chatDoc = await FirebaseFirestore.instance.collection('chats').doc(widget.chatId).get();
      if (chatDoc.exists) {
        final participants = List<String>.from(chatDoc.data()?['participants'] ?? []);
        List<Map<String, dynamic>> members = [];
        // একজন একজন করে নয়: ৩০ জন করে একসাথে, সব ভাগ একই সময়ে
        final chunks = <List<String>>[
          for (var i = 0; i < participants.length; i += 30) participants.skip(i).take(30).toList()
        ];
        final snaps = await Future.wait(chunks.map((ids) => FirebaseFirestore.instance
            .collection('users')
            .where(FieldPath.documentId, whereIn: ids)
            .get()));
        for (final snap in snaps) {
          for (final uDoc in snap.docs) {
            members.add({
              'uid': uDoc.id,
              'name': uDoc.data()['displayName'] ?? 'Study Buddy',
              'photoUrl': uDoc.data()['photoUrl'] ?? '',
            });
          }
        }
        if (mounted) {
          setState(() {
            _groupMembers = members;
          });
        }
      }
    } catch (e) {
      debugPrint('Error fetching members: $e');
    }
  }

  void _onTextChanged() {
    if (!widget.isGroupChat) return;

    final text = _messageController.text;
    final selection = _messageController.selection;
    if (selection.baseOffset <= 0) {
      if (_isTypingMention) setState(() => _isTypingMention = false);
      return;
    }

    final textBeforeCursor = text.substring(0, selection.baseOffset);
    final lastAtSignIndex = textBeforeCursor.lastIndexOf('@');

    if (lastAtSignIndex != -1) {
      if (lastAtSignIndex == 0 || textBeforeCursor[lastAtSignIndex - 1] == ' ' || textBeforeCursor[lastAtSignIndex - 1] == '\n') {
        final query = textBeforeCursor.substring(lastAtSignIndex + 1);
        if (!query.contains(' ') && !query.contains('\n')) {
          if (!_isTypingMention || _mentionQuery != query) {
            setState(() {
              _isTypingMention = true;
              _mentionQuery = query.toLowerCase();
            });
          }
          return;
        }
      }
    }
    if (_isTypingMention) {
      setState(() => _isTypingMention = false);
    }
  }

  void _insertMention(String name) {
    final text = _messageController.text;
    final selection = _messageController.selection;
    final textBeforeCursor = text.substring(0, selection.baseOffset);
    final textAfterCursor = text.substring(selection.baseOffset);

    final lastAtSignIndex = textBeforeCursor.lastIndexOf('@');
    if (lastAtSignIndex != -1) {
      final newTextBefore = textBeforeCursor.substring(0, lastAtSignIndex);
      final mentionText = '@$name ';

      _messageController.value = TextEditingValue(
        text: newTextBefore + mentionText + textAfterCursor,
        selection: TextSelection.collapsed(offset: newTextBefore.length + mentionText.length),
      );
      setState(() {
        _isTypingMention = false;
        _mentionQuery = '';
      });
    }
  }

  Future<void> _ensureChatDocumentExists() async {
    final chatRef = FirebaseFirestore.instance.collection('chats').doc(widget.chatId);
    final doc = await chatRef.get();
    if (!doc.exists) {
      await chatRef.set({
        'participants': [_currentUser!.uid, widget.receiverId],
        'isGroup': false,
        'createdAt': FieldValue.serverTimestamp(),
        'unreadCount': {_currentUser.uid: 0, widget.receiverId!: 0},
      });
    }
  }

  @override
  void dispose() {
    if (ChatCore.openChatId == widget.chatId) {
      ChatCore.openChatId = null;
      ChatBubbleMode.setOpen(null);
    }
    _typing.clear();
    _typingTick?.cancel();
    _recTimer?.cancel();
    _recorder.dispose();
    _chatSub?.cancel();
    _scrollController.removeListener(_onScroll);
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _editMessageInFirestore(String msgId, String newContent) async {
    if (_currentUser == null) return;
    final chatRef = FirebaseFirestore.instance.collection('chats').doc(widget.chatId);

    await chatRef.collection('messages').doc(msgId).update({
      'content': newContent,
      'isEdited': true,
    });
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _currentUser == null) return;

    _messageController.clear();
    _scrollToBottom();

    if (_editingMessageId != null) {
      final msgId = _editingMessageId!;
      setState(() {
        _editingMessageId = null;
      });
      await _editMessageInFirestore(msgId, text);
    } else {
      await _addMessageToFirestore(content: text, type: 'text');
    }
  }

  Future<void> _addMessageToFirestore({
    required String content,
    required String type,
    String? fileName,
    int? fileSize,
    Map<String, dynamic> extra = const {},
  }) async {
    if (_currentUser == null) return;
    final fields = <String, dynamic>{
      if (fileName != null) 'fileName': fileName,
      if (fileSize != null) 'fileSize': fileSize,
      ...extra,
    };
    if (_replyingToMessage != null) {
      fields['replyToId'] = _replyingToMessage!['id'];
      fields['replyToSenderName'] = _replyingToMessage!['senderName'];
      fields['replyToContent'] = _replyingToMessage!['content'];
      fields['replyToType'] = _replyingToMessage!['type'];
    }
    if (mounted) setState(() => _replyingToMessage = null);
    _typing.clear();
    // মেসেজ লেখা + শেষ মেসেজ + অন্যদের না-পড়া সংখ্যা + নিজের "দেখেছি" এক জায়গায়
    await ChatCore.send(widget.chatId, type: type, content: content, fields: fields);
  }

  // ---------------- ভয়েস মেসেজ ----------------
  Future<void> _startRecording() async {
    try {
      if (!await _recorder.hasPermission()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(trx('Microphone permission is needed for voice messages.', 'ভয়েস মেসেজের জন্য মাইকের অনুমতি লাগবে।'))));
        }
        return;
      }
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 22050), path: path);
      HapticFeedback.mediumImpact();
      setState(() {
        _recording = true;
        _recStart = DateTime.now();
      });
      _recTimer?.cancel();
      _recTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (!mounted) return;
        setState(() {});
        // ৫ মিনিটের বেশি হলে নিজে থেকেই পাঠিয়ে দেয়
        if (_recStart != null && DateTime.now().difference(_recStart!).inMinutes >= 5) _stopRecording(send: true);
      });
    } catch (e) {
      debugPrint('record start: $e');
    }
  }

  Future<void> _stopRecording({required bool send}) async {
    _recTimer?.cancel();
    final started = _recStart;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (_) {}
    if (mounted) setState(() => _recording = false);
    if (!send || path == null || started == null) return;
    final ms = DateTime.now().difference(started).inMilliseconds;
    if (ms < 800) return; // খুব ছোট — ভুল চাপ
    setState(() => _isUploading = true);
    try {
      final ref = FirebaseStorage.instance.ref().child('chat_media').child(widget.chatId).child('${DateTime.now().millisecondsSinceEpoch}_voice.m4a');
      final snap = await ref.putFile(File(path), SettableMetadata(contentType: 'audio/mp4'));
      final url = await snap.ref.getDownloadURL();
      await _addMessageToFirestore(content: url, type: 'audio', extra: {'durationMs': ms});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(trx('Could not send the voice message: $e', 'ভয়েস মেসেজ পাঠানো যায়নি: $e'))));
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _sendSticker() async {
    final s = await pickSticker(context);
    if (s != null) await _addMessageToFirestore(content: s, type: 'sticker');
  }

  Future<void> _sendPoll() async {
    final p = await createPoll(context);
    if (p == null) return;
    await _addMessageToFirestore(content: p['question'] as String, type: 'poll', extra: {'poll': p, 'votes': <String, int>{}});
  }

  Future<void> _pickAndUploadFile({bool pickImage = true, ImageSource source = ImageSource.gallery}) async {
    if (_isUploading) return;

    File? fileToUpload;
    String? fileName;

    if (pickImage) {
      final pickedFile = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 70,
      );
      if (pickedFile != null) {
        fileToUpload = File(pickedFile.path);
        fileName = pickedFile.name;
      }
    } else {
      final result = await fp.FilePicker.platform.pickFiles(
        type: fp.FileType.custom,
        allowedExtensions: ['pdf', 'doc', 'docx', 'txt'],
      );
      if (result != null && result.files.single.path != null) {
        fileToUpload = File(result.files.single.path!);
        fileName = result.files.single.name;
      }
    }

    if (fileToUpload == null) return;

    setState(() => _isUploading = true);

    try {
      final fileType = pickImage ? 'image' : 'file';
      final cleanName = (fileName ?? 'media').replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final ref = FirebaseStorage.instance
          .ref()
          .child('chat_media')
          .child(widget.chatId)
          .child('${DateTime.now().millisecondsSinceEpoch}_$cleanName');

      final metadata = SettableMetadata(
        contentType: pickImage ? 'image/jpeg' : null,
      );

      final uploadTask = ref.putFile(fileToUpload, metadata);
      final snapshot = await uploadTask;
      final downloadUrl = await snapshot.ref.getDownloadURL();
      final fileSize = await fileToUpload.length();

      await _addMessageToFirestore(
        content: downloadUrl,
        type: fileType,
        fileName: fileName ?? cleanName,
        fileSize: fileSize,
      );
    } catch (e) {
      debugPrint('Failed to upload file: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(trx('Failed to upload file: $e', 'ফাইল আপলোড করা যায়নি: $e'))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isUploading = false);
      }
    }
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.minScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  // _getThemeDecoration moved to ChatThemeManager

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final Map<String, dynamic> chatData = _chatData;
    {

        final themeName = chatData['theme'] as String? ?? 'default';
        final nicknames = chatData['nicknames'] as Map<String, dynamic>? ?? {};
        final blocked = chatData['blocked'] as Map<String, dynamic>? ?? {};

        // Nickname for the other user
        final receiverNickname = widget.receiverId != null ? nicknames[widget.receiverId] as String? : null;
        final chatTitle = receiverNickname ?? widget.chatName;

        // Block status
        final isMutedByMe = widget.receiverId != null && (blocked[_currentUser?.uid] == true);
        final isMutedByOther = widget.receiverId != null && (blocked[widget.receiverId] == true);
        final isBlocked = isMutedByMe || isMutedByOther;

        return Scaffold( // Main Scaffold
          backgroundColor: theme.colorScheme.surface,
          appBar: AppBar( // Custom AppBar
            elevation: 0.5,
            backgroundColor: theme.cardColor,
            title: widget.isGroupChat
                ? _buildGroupAppBarTitle(context)
                : _buildOneOnOneAppBarTitle(context, chatTitle),
            actions: [ // Actions
              IconButton(
                tooltip: trx('Search in chat', 'চ্যাটে খুঁজুন'),
                icon: const Icon(Icons.search_rounded),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ChatSearchScreen(chatId: widget.chatId))),
              ),
              if (!widget.isGroupChat)
                IconButton(
                  tooltip: trx('Media & files', 'ছবি ও ফাইল'),
                  icon: const Icon(Icons.perm_media_outlined),
                  onPressed: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => ChatMediaScreen(chatId: widget.chatId, title: widget.chatName))),
                ),
              if (widget.isGroupChat)
                IconButton(
                  icon: const Icon(Icons.more_vert),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => GroupDetailsScreen(
                          groupId: widget.chatId,
                          groupName: widget.chatName,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
          body: Container(
            decoration: ChatThemeManager.getThemeDecoration(themeName, isDark),
            child: Column( // Body with messages and input
              children: [
                Expanded(
                  child: StreamBuilder<QuerySnapshot>(
                    stream: _messagesStream,
                    builder: (context, snapshot) {
                      // নতুন পাতার stream চালু হওয়ার মুহূর্তে পুরনো ডেটা আসে (waiting); তখন হিসাব বদলাই না
                      if (snapshot.hasData && snapshot.connectionState == ConnectionState.active) {
                        _lastDocs = snapshot.data!.docs;
                        _hasMore = _lastDocs!.length >= _limit;
                        _loadingMore = false;
                      }
                      final messages = _lastDocs;
                      if (messages == null) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (messages.isEmpty) {
                        return Center(child: Text(trx('Say hello! 👋', 'হ্যালো বলুন! 👋')));
                      }

                      return ListView.builder(
                        controller: _scrollController,
                        reverse: true,
                        padding: const EdgeInsets.all(8.0),
                        itemCount: messages.length + (_hasMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index == messages.length) {
                            // সবচেয়ে উপরে: আগের মেসেজ আসছে
                            return const Padding(
                              padding: EdgeInsets.all(12),
                              child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
                            );
                          }
                          final message = messages[index];
                          final data = message.data() as Map<String, dynamic>;
                          final isMe = data['senderId'] == _currentUser?.uid;
                          final isFirstMessage = index == messages.length - 1 ||
                              (messages[index + 1].data() as Map<String, dynamic>)['senderId'] != data['senderId'];
                          final isSystemMessage = data['senderId'] == 'system';

                          if (isSystemMessage) {
                            return _SystemMessageBubble(message: data['content'] ?? '');
                          }

                          // গ্রুপে "কে কে দেখেছে" শুধু আমার সবচেয়ে নতুন মেসেজে
                          final bool showSeenIndicator = index == 0 && isMe;

                          void reply(Map<String, dynamic> msg) {
                            setState(() {
                              _replyingToMessage = msg;
                              _editingMessageId = null;
                            });
                          }

                          final replyMsg = {
                            'id': message.id,
                            'senderName': data['senderName'] ?? 'User',
                            'content': data['content'] ?? '',
                            'type': data['type'] ?? 'text',
                          };

                          return SwipeToReply(
                            isMe: isMe,
                            onReply: () => data['isDeleted'] == true ? null : reply(replyMsg),
                            child: _MessageBubble(
                              data: data,
                              isMe: isMe,
                              isGroupChat: widget.isGroupChat,
                              themeName: themeName,
                              messageId: message.id,
                              chatId: widget.chatId,
                              showSeenIndicator: showSeenIndicator,
                              chatData: chatData,
                              receiverId: widget.receiverId,
                              onReply: reply,
                              onEdit: (msgId, content) {
                                _messageController.text = content;
                                setState(() {
                                  _editingMessageId = msgId;
                                  _replyingToMessage = null;
                                });
                              },
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                if (_isUploading)
                  const Padding(
                    padding: EdgeInsets.all(8.0),
                    child: LinearProgressIndicator(),
                  ),
                _buildMentionList(),
                _buildEditPreview(),
                _buildReplyPreview(),
                _buildMessageInput(theme, isBlocked, isMutedByMe),
              ],
            ),
          ),
        );
      }
  }

  Widget _buildMentionList() {
    if (!_isTypingMention || _groupMembers.isEmpty) return const SizedBox.shrink();

    final filteredMembers = _groupMembers.where((m) {
      final name = (m['name'] as String).toLowerCase();
      return name.startsWith(_mentionQuery) || name.contains(' $_mentionQuery');
    }).toList();

    if (filteredMembers.isEmpty) return const SizedBox.shrink();

    return Container(
      constraints: const BoxConstraints(maxHeight: 150),
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: filteredMembers.length,
        itemBuilder: (context, index) {
          final member = filteredMembers[index];
          final photoUrl = member['photoUrl'] as String;
          return ListTile(
            leading: CircleAvatar(
              radius: 14,
              backgroundImage: photoUrl.isNotEmpty ? CachedNetworkImageProvider(photoUrl) : null,
              child: photoUrl.isEmpty ? const Icon(Icons.person, size: 14) : null,
            ),
            title: Text(member['name'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            onTap: () => _insertMention(member['name']),
          );
        },
      ),
    );
  }

  // AppBar for One-on-One Chat
  Widget _buildOneOnOneAppBarTitle(BuildContext context, String displayName) {
    return FutureBuilder<DocumentSnapshot>(
      future: _receiverFuture, // একবারই আনা হয়, প্রতিবার নয়
      builder: (context, userSnapshot) {
        String photoUrl = '';
        Color statusColor = Colors.red;

        if (userSnapshot.hasData && userSnapshot.data!.data() != null) {
          final userData = userSnapshot.data!.data() as Map<String, dynamic>;
          photoUrl = userData['photoUrl'] ?? '';
          final lastSeenTimestamp = userData['lastSeen'] as Timestamp?;
          if (lastSeenTimestamp != null) {
            final lastSeen = lastSeenTimestamp.toDate();
            final difference = DateTime.now().difference(lastSeen);
            if (difference.inMinutes < 10) {
              final appActive = userData['appActive'] as bool? ?? false;
              if (appActive && difference.inMinutes < 2) {
                statusColor = Colors.green;
              } else {
                statusColor = Colors.amber;
              }
            }
          }
        }

        ImageProvider? avatarImage;
        if (photoUrl.isNotEmpty) {
          avatarImage = avatarImageProvider(photoUrl);
        }

        return GestureDetector(
          onTap: () {
            if (widget.receiverId != null) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ChatProfileScreen(
                    chatId: widget.chatId,
                    receiverId: widget.receiverId!,
                    receiverName: widget.chatName,
                  ),
                ),
              );
            }
          },
          child: Row(
            children: [
              Stack(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundImage: avatarImage,
                    child: avatarImage == null ? const Icon(Icons.person, size: 20) : null,
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Theme.of(context).cardColor, width: 2),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                    if (_typingLabel() != null)
                      Text(_typingLabel()!, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary, fontStyle: FontStyle.italic))
                    else if (statusColor == Colors.green)
                      Text(trx('Active now', 'এখন সক্রিয়'), style: const TextStyle(fontSize: 12, color: Colors.green)),
                  ],
                ),
              ),
            ],
          ),
        );
      }
    );
  }

  /// "লিখছে…" (১-১) বা "রাকিব লিখছে…" (গ্রুপ)
  String? _typingLabel() {
    final me = _currentUser?.uid ?? '';
    final who = ChatCore.typingUids(_chatData, me);
    if (who.isEmpty) return null;
    if (!widget.isGroupChat) return trx('typing…', 'লিখছে…');
    final names = who.map((u) => (UserProfileCache.peek(u)?['displayName'] ?? _groupMembers.firstWhere((m) => m['uid'] == u, orElse: () => {'name': ''})['name']).toString()).where((n) => n.isNotEmpty).toList();
    if (names.isEmpty) return trx('someone is typing…', 'কেউ লিখছে…');
    return trx('${names.first} is typing…', '${names.first} লিখছে…');
  }

  // AppBar for Group Chat
  Widget _buildGroupAppBarTitle(BuildContext context) {
    final groupData = _chatData;
    {
        final groupPhotoUrl = groupData['groupPhotoUrl'] as String?;

        return GestureDetector(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => GroupDetailsScreen(
                  groupId: widget.chatId,
                  groupName: widget.chatName,
                ),
              ),
            );
          },
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundImage: groupPhotoUrl != null ? CachedNetworkImageProvider(groupPhotoUrl) : null,
                child: groupPhotoUrl == null ? const Icon(Icons.groups_rounded, size: 20) : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.chatName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                    _typingLabel() != null
                        ? Text(_typingLabel()!, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary, fontStyle: FontStyle.italic))
                        : Text(trx('Tap for group info', 'গ্রুপের তথ্য দেখতে চাপুন'), style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
            ],
          ),
        );
      }
  }

  Widget _buildEditPreview() {
    if (_editingMessageId == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final text = _messageController.text;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: theme.cardColor,
        border: Border(top: BorderSide(color: theme.dividerColor, width: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 36,
            color: Colors.orange,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Editing Message'.tr(),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: Colors.orange,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: const TextStyle(fontSize: 13, color: Colors.grey),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () {
              _messageController.clear();
              setState(() {
                _editingMessageId = null;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildReplyPreview() {
    if (_replyingToMessage == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final replySender = _replyingToMessage!['senderName'] ?? 'User';
    final replyContent = _replyingToMessage!['content'] ?? '';
    final replyType = _replyingToMessage!['type'] ?? 'text';

    String displayContent = replyContent;
    if (replyType != 'text') {
      displayContent = ChatCore.preview(replyType, replyContent);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: theme.cardColor,
        border: Border(top: BorderSide(color: theme.dividerColor, width: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 36,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${'Replying to'.tr()} $replySender',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  displayContent,
                  style: const TextStyle(fontSize: 13, color: Colors.grey),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () {
              setState(() {
                _replyingToMessage = null;
              });
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMessageInput(ThemeData theme, bool isBlocked, bool isMutedByMe) {
    if (isBlocked) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 16.0),
        decoration: BoxDecoration(
          color: theme.cardColor,
          border: Border(top: BorderSide(color: theme.dividerColor, width: 0.5)),
        ),
        child: SafeArea(
          child: Center(
            child: Text(
              isMutedByMe
                  ? 'You have muted this chat. Enable messages in settings to chat.'.tr()
                  : 'Messages are disabled for this chat.'.tr(),
              style: TextStyle(color: Colors.grey.shade500, fontWeight: FontWeight.bold, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 12.0),
      decoration: BoxDecoration(
        color: theme.cardColor,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, -5),
          ),
        ],
      ),
      child: SafeArea(
        child: _recording
            ? Row(
                children: [
                  IconButton(
                    tooltip: trx('Cancel', 'বাতিল'),
                    icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                    onPressed: () => _stopRecording(send: false),
                  ),
                  const Icon(Icons.fiber_manual_record_rounded, color: Colors.redAccent, size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      () {
                        final d = DateTime.now().difference(_recStart ?? DateTime.now());
                        final t = '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
                        return trx('Recording… $t', 'রেকর্ড হচ্ছে… ${LanguageManager().isBengali ? LanguageManager.toBnDigits(t) : t}');
                      }(),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  FloatingActionButton(
                    onPressed: () => _stopRecording(send: true),
                    mini: true,
                    elevation: 2,
                    backgroundColor: theme.colorScheme.primary,
                    child: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                  ),
                ],
              )
            : Row(
                children: [
                  // Attachment Button
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline_rounded),
                    tooltip: trx('Photo, file, poll…', 'ছবি, ফাইল, ভোট…'),
                    onPressed: _showAttachmentMenu,
                    color: theme.colorScheme.primary,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      textCapitalization: TextCapitalization.sentences,
                      minLines: 1,
                      maxLines: 5,
                      decoration: InputDecoration(
                        hintText: trx('Type a message…', 'মেসেজ লিখুন…'),
                        filled: true,
                        fillColor: theme.colorScheme.surface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24.0),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10),
                        suffixIcon: IconButton(
                          tooltip: trx('Stickers', 'স্টিকার'),
                          icon: const Icon(Icons.emoji_emotions_outlined),
                          onPressed: _sendSticker,
                        ),
                      ),
                      onSubmitted: (_) => _sendMessage(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // লেখা থাকলে পাঠাও, না থাকলে ভয়েস মেসেজ
                  FloatingActionButton(
                    onPressed: (_hasText || _editingMessageId != null) ? _sendMessage : _startRecording,
                    mini: true,
                    elevation: 2,
                    backgroundColor: theme.colorScheme.primary,
                    tooltip: (_hasText || _editingMessageId != null) ? trx('Send', 'পাঠান') : trx('Voice message', 'ভয়েস মেসেজ'),
                    child: Icon((_hasText || _editingMessageId != null) ? Icons.send_rounded : Icons.mic_rounded, color: Colors.white, size: 20),
                  ),
                ],
              ),
      ),
    );
  }

  void _showAttachmentMenu() {
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Wrap(
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.camera_alt_rounded),
                title: Text(trx('Camera', 'ক্যামেরা')),
                onTap: () {
                  Navigator.of(context).pop();
                  _pickAndUploadFile(pickImage: true, source: ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_rounded),
                title: Text(trx('Gallery', 'গ্যালারি')),
                onTap: () {
                  Navigator.of(context).pop();
                  _pickAndUploadFile(pickImage: true, source: ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const Icon(Icons.insert_drive_file_rounded),
                title: Text(trx('Document (PDF)', 'ডকুমেন্ট (PDF)')),
                onTap: () {
                  Navigator.of(context).pop();
                  _pickAndUploadFile(pickImage: false);
                },
              ),
              ListTile(
                leading: const Icon(Icons.poll_outlined),
                title: Text(trx('Poll', 'ভোট (Poll)')),
                onTap: () {
                  Navigator.of(context).pop();
                  _sendPoll();
                },
              ),
              ListTile(
                leading: const Icon(Icons.emoji_emotions_outlined),
                title: Text(trx('Sticker', 'স্টিকার')),
                onTap: () {
                  Navigator.of(context).pop();
                  _sendSticker();
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

// --- Message Bubble Widgets ---

class _MessageBubble extends StatelessWidget {
  final Map<String, dynamic> data;
  final bool isMe;
  final bool isGroupChat;
  final String themeName;
  final String messageId;
  final String chatId;
  final bool showSeenIndicator;
  final Map<String, dynamic> chatData;
  final String? receiverId;
  final Function(Map<String, dynamic> msg)? onReply;
  final Function(String msgId, String content)? onEdit;

  const _MessageBubble({
    required this.data,
    required this.isMe,
    required this.isGroupChat,
    required this.themeName,
    required this.messageId,
    required this.chatId,
    required this.showSeenIndicator,
    required this.chatData,
    this.receiverId,
    this.onReply,
    this.onEdit,
  });

  Color _getBubbleColor(String? themeName, bool isMe, ThemeData themeData) {
    if (data['isDeleted'] == true) {
      return themeData.brightness == Brightness.dark
          ? Colors.grey.withValues(alpha: 0.1)
          : Colors.grey.withValues(alpha: 0.2);
    }
    if (themeName == null || themeName == 'default') {
      return isMe ? themeData.colorScheme.primary : themeData.cardColor;
    }
    if (!isMe) {
      return themeData.brightness == Brightness.dark
          ? Colors.black.withValues(alpha: 0.4)
          : Colors.white.withValues(alpha: 0.7);
    }
    switch (themeName) {
      case 'sunset': return const Color(0xFFFF7E5F);
      case 'forest': return const Color(0xFF11998E);
      case 'ocean': return const Color(0xFF02AABD);
      case 'midnight': return const Color(0xFF203A43);
      case 'lavender': return const Color(0xFFB19FFB);
      default: return themeData.colorScheme.primary;
    }
  }

  Color _getBubbleTextColor(String? themeName, bool isMe, ThemeData themeData) {
    if (data['isDeleted'] == true) {
      return themeData.colorScheme.onSurface.withValues(alpha: 0.6);
    }
    if (themeName == null || themeName == 'default') {
      return isMe ? Colors.white : themeData.colorScheme.onSurface;
    }
    if (!isMe) {
      return themeData.colorScheme.onSurface;
    }
    return Colors.white;
  }

  void _showMessageOptions(BuildContext context) {
    if (data['isDeleted'] == true) return; // Disable options for deleted messages

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Reactions'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: ['👍', '❤️', '😂', '😮', '😢', '🙏'].map((emoji) {
                    return InkWell(
                      onTap: () async {
                        Navigator.pop(ctx);
                        final myId = FirebaseAuth.instance.currentUser?.uid;
                        if (myId != null) {
                          final reactions = Map<String, dynamic>.from(data['reactions'] ?? {});
                          if (reactions[myId] == emoji) {
                            await FirebaseFirestore.instance
                                .collection('chats')
                                .doc(chatId)
                                .collection('messages')
                                .doc(messageId)
                                .update({'reactions.$myId': FieldValue.delete()});
                          } else {
                            await FirebaseFirestore.instance
                                .collection('chats')
                                .doc(chatId)
                                .collection('messages')
                                .doc(messageId)
                                .update({'reactions.$myId': emoji});
                          }
                        }
                      },
                      child: Text(
                        emoji,
                        style: const TextStyle(fontSize: 28),
                      ),
                    );
                  }).toList(),
                ),
                const Divider(height: 32),
                ListTile(
                  leading: const Icon(Icons.reply_rounded),
                  title: Text('Reply'.tr()),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (onReply != null) {
                      onReply!({
                        'id': messageId,
                        'senderName': data['senderName'] ?? 'User',
                        'content': data['content'] ?? '',
                        'type': data['type'] ?? 'text',
                      });
                    }
                  },
                ),
                if ((data['type'] ?? 'text') == 'text')
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: Text('Copy Text'.tr()),
                  onTap: () {
                    Navigator.pop(ctx);
                    Clipboard.setData(ClipboardData(text: data['content'] ?? ''));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Message copied to clipboard!'.tr())),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.shortcut_rounded),
                  title: Text(trx('Forward', 'ফরোয়ার্ড')),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.push(context, MaterialPageRoute(builder: (_) => ForwardScreen(message: data, fromChatId: chatId)));
                  },
                ),
                if (isMe && isGroupChat)
                  ListTile(
                    leading: const Icon(Icons.done_all_rounded),
                    title: Text(trx('Seen by', 'কে কে দেখেছে')),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showSeenBy(context);
                    },
                  ),
                if (!isMe)
                  ListTile(
                    leading: const Icon(Icons.flag_outlined, color: Colors.orange),
                    title: Text(trx('Report', 'রিপোর্ট করুন')),
                    onTap: () {
                      Navigator.pop(ctx);
                      reportContent(context,
                          chatId: chatId, messageId: messageId, reportedUid: data['senderId'] as String?, text: data['content']?.toString());
                    },
                  ),
                if (isMe && data['type'] == 'text')
                  ListTile(
                    leading: const Icon(Icons.edit_rounded),
                    title: Text('Edit'.tr()),
                    onTap: () {
                      Navigator.pop(ctx);
                      if (onEdit != null) {
                        onEdit!(messageId, data['content'] ?? '');
                      }
                    },
                  ),
                if (isMe)
                  ListTile(
                    leading: const Icon(Icons.delete_outline_rounded, color: Colors.red),
                    title: Text('Delete'.tr(), style: const TextStyle(color: Colors.red)),
                    onTap: () async {
                      Navigator.pop(ctx);
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (dialogCtx) => AlertDialog(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          title: Text('Delete Message'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
                          content: Text('Are you sure you want to delete this message?'.tr()),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(dialogCtx, false),
                              child: Text('Cancel'.tr()),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                              onPressed: () => Navigator.pop(dialogCtx, true),
                              child: Text('Delete'.tr(), style: const TextStyle(color: Colors.white)),
                            ),
                          ],
                        ),
                      );
                      if (confirm == true) {
                        await FirebaseFirestore.instance
                            .collection('chats')
                            .doc(chatId)
                            .collection('messages')
                            .doc(messageId)
                            .update({
                              'content': 'This message was deleted',
                              'isDeleted': true,
                            });
                      }
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  DateTime? get _sentAt => (data['timestamp'] as Timestamp?)?.toDate();

  /// গ্রুপে আমার মেসেজ কারা দেখেছে
  Future<void> _showSeenBy(BuildContext context) async {
    final ids = ChatCore.seenBy(_sentAt, chatData, data['senderId'] as String? ?? '');
    final names = <String>[];
    for (final id in ids) {
      names.add(((await UserProfileCache.get(id))['displayName'] ?? 'Study Buddy').toString());
    }
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: names.isEmpty
            ? Padding(padding: const EdgeInsets.all(24), child: Text(trx('No one has seen it yet.', 'এখনো কেউ দেখেনি।')))
            : ListView(shrinkWrap: true, children: [
                for (final n in names) ListTile(leading: const Icon(Icons.done_all_rounded, color: Colors.blue), title: Text(n)),
              ]),
      ),
    );
  }

  /// আমার মেসেজের নিচে ✓ / ✓✓ / নীল ✓✓ (১-১ চ্যাট)
  Widget? _ticks(Color textColor) {
    if (!isMe || isGroupChat || receiverId == null || data['isDeleted'] == true) return null;
    final st = ChatCore.statusFor(_sentAt, chatData, receiverId!);
    return Icon(
      st == 0 ? Icons.done_rounded : Icons.done_all_rounded,
      size: 14,
      color: st == 2 ? (themeName == 'default' ? Colors.lightBlueAccent : Colors.white) : textColor.withValues(alpha: 0.7),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context); // Theme
    final alignment = isMe ? Alignment.centerRight : Alignment.centerLeft; // Alignment
    final color = _getBubbleColor(themeName, isMe, theme);
    final textColor = _getBubbleTextColor(themeName, isMe, theme);

    // Generate a color from sender's name for group chats
    final List<Color> nameColors = [Colors.blue, Colors.green, Colors.purple, Colors.orange, Colors.teal, Colors.pink];
    final senderName = data['senderName'] ?? 'User';
    final nameColor = isMe
        ? Colors.transparent
        : nameColors[senderName.hashCode % nameColors.length];

    final timestamp = (data['timestamp'] as Timestamp?)?.toDate();
    final timeString = timestamp != null ? DateFormat('h:mm a').format(timestamp) : '';

    // স্টিকারের নিচে বাবল নেই, তাই সময়/ফরোয়ার্ড লেখা সাধারণ রঙে
    final metaColor = (data['type'] == 'sticker' && data['isDeleted'] != true ? theme.colorScheme.onSurface : textColor).withValues(alpha: 0.7);

    final reactionsMap = Map<String, dynamic>.from(data['reactions'] ?? {});
    final List<String> uniqueEmojis = [];
    reactionsMap.forEach((uid, emoji) {
      if (!uniqueEmojis.contains(emoji)) {
        uniqueEmojis.add(emoji);
      }
    });

    return Container(
      alignment: alignment,
      margin: const EdgeInsets.symmetric(vertical: 6.0, horizontal: 8.0),
      child: Column(
        crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (isGroupChat && !isMe)
            Padding(
              padding: const EdgeInsets.only(left: 12.0, bottom: 4.0),
              child: Text(
                senderName,
                style: TextStyle(
                  fontSize: 12,
                  color: nameColor,
                  fontWeight: FontWeight.bold),
              ),
            ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              GestureDetector(
                onLongPress: () => _showMessageOptions(context),
                child: Container(
                  constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                  padding: data['type'] == 'sticker' ? const EdgeInsets.all(2) : const EdgeInsets.all(12.0),
                  decoration: data['type'] == 'sticker' && data['isDeleted'] != true
                      ? null
                      : BoxDecoration(
                    color: color,
                    border: (isMe || themeName != 'default') ? null : Border.all(color: theme.dividerColor.withValues(alpha: 0.5)),
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(16),
                      topRight: const Radius.circular(16),
                      bottomLeft: isMe ? const Radius.circular(16) : const Radius.circular(4),
                      bottomRight: isMe ? const Radius.circular(4) : const Radius.circular(16),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (data['forwarded'] == true && data['isDeleted'] != true) ...[
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.shortcut_rounded, size: 12, color: metaColor),
                          const SizedBox(width: 3),
                          Text(trx('Forwarded', 'ফরোয়ার্ড করা'), style: TextStyle(fontSize: 10, fontStyle: FontStyle.italic, color: metaColor)),
                        ]),
                        const SizedBox(height: 4),
                      ],
                      if (data['replyToId'] != null) ...[
                        _buildReplyQuote(context, textColor),
                        const SizedBox(height: 6),
                      ],
                      _buildMessageContent(context, textColor),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            timeString,
                            style: TextStyle(fontSize: 10, color: metaColor),
                          ),
                          if (_ticks(textColor) != null) ...[const SizedBox(width: 4), _ticks(textColor)!],
                          if (data['isEdited'] == true && data['isDeleted'] != true) ...[
                            const SizedBox(width: 4),
                            Text(
                              '(${'Edited'.tr()})',
                              style: TextStyle(
                                fontSize: 9,
                                color: textColor.withValues(alpha: 0.7),
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (reactionsMap.isNotEmpty)
                Positioned(
                  bottom: -10,
                  right: isMe ? null : -6,
                  left: isMe ? -6 : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.1),
                          blurRadius: 4,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          uniqueEmojis.join(''),
                          style: const TextStyle(fontSize: 12),
                        ),
                        if (reactionsMap.length > 1) ...[
                          const SizedBox(width: 4),
                          Text(
                            '${reactionsMap.length}',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (showSeenIndicator && isGroupChat && data['isDeleted'] != true)
            Builder(builder: (context) {
              final n = ChatCore.seenBy(_sentAt, chatData, data['senderId'] as String? ?? '').length;
              if (n == 0) return const SizedBox.shrink();
              return InkWell(
                onTap: () => _showSeenBy(context),
                child: Padding(
                  padding: const EdgeInsets.only(top: 6.0, right: 4.0),
                  child: Text(
                    trx('Seen by $n', '${LanguageManager.toBnDigits('$n')} জন দেখেছে'),
                    style: TextStyle(fontSize: 10, color: theme.colorScheme.primary, fontWeight: FontWeight.bold),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildMessageContent(BuildContext context, Color textColor) {
    if (data['isDeleted'] == true) {
      return Text(
        'This message was deleted'.tr(),
        style: TextStyle(
          color: textColor.withValues(alpha: 0.5),
          fontStyle: FontStyle.italic,
          fontSize: 14,
        ),
      );
    }

    final type = data['type'] ?? 'text';
    final content = data['content'] ?? '';

    switch (type) {
      case 'image':
        return GestureDetector(
          onTap: () => _showFullScreenImage(context, content),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            // একবার নামলে ফোনে জমা থাকে, পরেরবার আর ডাউনলোড হয় না
            child: CachedNetworkImage(
              imageUrl: content,
              placeholder: (context, url) => const SizedBox(
                width: 160,
                height: 120,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              ),
              errorWidget: (context, url, error) => const Icon(Icons.broken_image),
            ),
          ),
        );
      case 'audio':
        return AudioMessage(url: content, durationMs: (data['durationMs'] as num?)?.toInt() ?? 0, color: textColor);
      case 'sticker':
        return StickerView(sticker: content);
      case 'poll':
        return PollMessage(data: data, chatId: chatId, messageId: messageId, textColor: textColor);
      case 'file':
        return _FileMessage(
          url: content,
          fileName: data['fileName'] ?? 'File',
          fileSize: data['fileSize'],
          textColor: textColor,
        );
      case 'text':
      default:
        return _buildHighlightedText(context, content, textColor);
    }
  }

  Widget _buildHighlightedText(BuildContext context, String text, Color textColor) {
    final link = urlRegex.firstMatch(text);
    if (link != null) {
      final style = TextStyle(color: textColor, fontSize: 15);
      final linkStyle = style.copyWith(decoration: TextDecoration.underline, fontWeight: FontWeight.w600);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RichText(text: TextSpan(children: linkifySpans(text, style, linkStyle))),
          LinkPreview(url: link.group(0)!, textColor: textColor),
        ],
      );
    }
    if (!text.contains('@')) {
      return Text(text, style: TextStyle(color: textColor, fontSize: 15));
    }

    final words = text.split(' ');
    List<TextSpan> spans = [];

    for (int i = 0; i < words.length; i++) {
      final word = words[i];
      if (word.startsWith('@') && word.length > 1) {
        spans.add(
          TextSpan(
            text: '$word ',
            style: TextStyle(
              color: isMe ? Colors.white : Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
              fontSize: 15,
            ),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: '$word ',
            style: TextStyle(color: textColor, fontSize: 15),
          ),
        );
      }
    }

    return RichText(
      text: TextSpan(children: spans),
    );
  }

  void _showFullScreenImage(BuildContext context, String imageUrl) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black, elevation: 0),
          body: Center(
            child: InteractiveViewer(
              child: CachedNetworkImage(imageUrl: imageUrl),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReplyQuote(BuildContext context, Color textColor) {
    final replySender = data['replyToSenderName'] ?? 'User';
    final replyContent = data['replyToContent'] ?? '';
    final replyType = data['replyToType'] ?? 'text';

    String displayContent = replyContent;
    if (replyType != 'text') {
      displayContent = ChatCore.preview(replyType, replyContent);
    }

    final barColor = isMe ? Colors.white.withValues(alpha: 0.6) : Theme.of(context).colorScheme.primary;
    final bgColor = isMe ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.05);

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 3,
            height: 28,
            color: barColor,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  replySender,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                    color: isMe ? Colors.white.withValues(alpha: 0.9) : Theme.of(context).colorScheme.primary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  displayContent,
                  style: TextStyle(
                    fontSize: 12,
                    color: textColor.withValues(alpha: 0.8),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FileMessage extends StatefulWidget {
  final String url;
  final String fileName;
  final int? fileSize;
  final Color textColor;

  const _FileMessage({
    required this.url,
    required this.fileName,
    this.fileSize,
    required this.textColor,
  });

  @override
  State<_FileMessage> createState() => _FileMessageState();
}

class _FileMessageState extends State<_FileMessage> {
  bool _isDownloading = false;
  double _progress = 0.0;

  String _formatBytes(int bytes) {
    if (bytes <= 0) return "0 B";
    const suffixes = ["B", "KB", "MB", "GB"];
    var i = (bytes.toString().length - 1) ~/ 3;
    return '${(bytes / (1 << (i * 10))).toStringAsFixed(1)} ${suffixes[i]}';
  }

  Future<void> _downloadAndOpenFile() async {
    setState(() {
      _isDownloading = true;
      _progress = 0.0;
    });

    try {
      final directory = await getApplicationDocumentsDirectory();
      final filePath = '${directory.path}/${widget.fileName}';
      final file = File(filePath);

      // If file already exists, open it directly
      if (await file.exists()) {
        await OpenFilex.open(filePath);
        setState(() => _isDownloading = false);
      } else {
        // Download the file
        final response = await http.get(Uri.parse(widget.url));
        if (response.statusCode == 200) {
          await file.writeAsBytes(response.bodyBytes);
        } else {
          throw Exception('Failed to download file: ${response.statusCode}');
        }

        await OpenFilex.open(filePath);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(trx('Could not open file: $e', 'ফাইল খোলা যায়নি: $e')),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      setState(() => _isDownloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: _isDownloading ? null : _downloadAndOpenFile,
      child: Container(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.insert_drive_file_rounded, color: widget.textColor, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.fileName,
                        style: TextStyle(color: widget.textColor, fontWeight: FontWeight.bold),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (widget.fileSize != null)
                        Text(
                          _formatBytes(widget.fileSize!),
                          style: TextStyle(color: widget.textColor.withValues(alpha: 0.7), fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (_isDownloading)
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: LinearProgressIndicator(
                  value: _progress,
                  backgroundColor: Colors.white.withValues(alpha: 0.3),
                  color: Colors.white,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SystemMessageBubble extends StatelessWidget {
  final String message;
  const _SystemMessageBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      margin: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 20.0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.grey.shade300,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: Colors.grey.shade800, fontStyle: FontStyle.italic),
        ),
      ),
    );
  }
}