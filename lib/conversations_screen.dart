import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'chat_screen.dart';
import 'bot_chat_screen.dart';
import 'user_profile_cache.dart';
import 'widgets/avatar_image.dart';
import 'language_manager.dart' show trx, LanguageManager;
import 'study_chat/background_access.dart';
import 'study_chat/chat_core.dart';

class ConversationsScreen extends StatefulWidget {
  final bool isEmbedded;
  const ConversationsScreen({super.key, this.isEmbedded = false});

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  late Stream<List<dynamic>> _combinedStream;
  final User? currentUser = FirebaseAuth.instance.currentUser;
  bool _showArchived = false;
  final Set<String> _deliveredMarked = {}; // একই মেসেজের জন্য বারবার "পৌঁছেছে" না লেখা

  /// আর্কাইভ করা কিন্তু তার পরে নতুন মেসেজ আসেনি (নতুন মেসেজ এলে নিজে থেকেই তালিকায় ফেরে)
  bool _isArchived(Map<String, dynamic> d) {
    final at = ((d['archivedBy'] as Map?)?[currentUser!.uid] as Timestamp?)?.toDate();
    if (at == null) return false;
    final last = (d['lastMessageTimestamp'] as Timestamp?)?.toDate();
    return last == null || !last.isAfter(at);
  }

  /// তালিকা দেখা মানে নতুন মেসেজ ফোনে পৌঁছেছে
  void _markDelivered(String chatId, Map<String, dynamic> d) {
    final last = (d['lastMessageTimestamp'] as Timestamp?)?.toDate();
    if (last == null || d['lastSenderId'] == currentUser!.uid) return;
    final mine = ((d['lastDelivered'] as Map?)?[currentUser!.uid] as Timestamp?)?.toDate();
    if (mine != null && !mine.isBefore(last)) return;
    final key = '$chatId@${last.millisecondsSinceEpoch}';
    if (_deliveredMarked.add(key)) ChatCore.markDelivered(chatId);
  }

  Future<void> _chatMenu(String chatId, Map<String, dynamic> d) async {
    final uid = currentUser!.uid;
    final pinned = (d['pinnedBy'] as Map?)?[uid] == true;
    final archived = _isArchived(d);
    final muted = (d['notifMutedBy'] as Map?)?[uid] == true;
    final unread = ((d['unreadCount'] as Map?)?[uid] as num?) ?? 0;
    final ref = ChatCore.chatRef(chatId);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
            title: Text(pinned ? trx('Unpin', 'পিন সরান') : trx('Pin to top', 'উপরে পিন করুন')),
            onTap: () => Navigator.pop(ctx, 'pin'),
          ),
          ListTile(
            leading: Icon(archived ? Icons.unarchive_outlined : Icons.archive_outlined),
            title: Text(archived ? trx('Unarchive', 'আর্কাইভ থেকে বের করুন') : trx('Archive', 'আর্কাইভ করুন')),
            subtitle: archived ? null : Text(trx('Comes back when a new message arrives', 'নতুন মেসেজ এলে আবার তালিকায় আসবে')),
            onTap: () => Navigator.pop(ctx, 'archive'),
          ),
          ListTile(
            leading: Icon(muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
            title: Text(muted ? trx('Turn notifications on', 'নোটিফিকেশন চালু করুন') : trx('Mute notifications', 'নোটিফিকেশন বন্ধ করুন')),
            onTap: () => Navigator.pop(ctx, 'mute'),
          ),
          if (unread > 0)
            ListTile(
              leading: const Icon(Icons.mark_chat_read_outlined),
              title: Text(trx('Mark as read', 'পড়া হয়েছে চিহ্ন দিন')),
              onTap: () => Navigator.pop(ctx, 'read'),
            ),
        ]),
      ),
    );
    switch (choice) {
      case 'pin':
        await _togglePinChat(chatId, pinned);
      case 'archive':
        await ref.update({'archivedBy.$uid': archived ? FieldValue.delete() : Timestamp.now()});
        if (!archived && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(trx('Chat archived', 'চ্যাট আর্কাইভ হলো')),
            persist: false,
            action: SnackBarAction(label: trx('Undo', 'ফেরত'), onPressed: () => ref.update({'archivedBy.$uid': FieldValue.delete()})),
          ));
        }
      case 'mute':
        await ref.update({'notifMutedBy.$uid': muted ? FieldValue.delete() : true});
      case 'read':
        await ChatCore.markRead(chatId);
    }
  }

  // Helper to create a consistent one-on-one chat ID
  String _getOneOnOneChatId(String userId1, String userId2) {
    if (userId1.compareTo(userId2) > 0) {
      return '${userId2}_$userId1';
    } else {
      return '${userId1}_$userId2';
    }
  }

  @override
  void initState() {
    super.initState();
    if (currentUser != null) {
      _combinedStream = _createCombinedStream();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) askBackgroundAccessOnce(context);
      });
    }
  }

  Stream<List<dynamic>> _createCombinedStream() {
    Stream<QuerySnapshot> chatsStream = FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: currentUser!.uid)
        .snapshots();

    Stream<QuerySnapshot> friendsStream = FirebaseFirestore.instance
        .collection('users')
        .doc(currentUser!.uid)
        .collection('friends')
        .where('status', isEqualTo: 'accepted')
        .snapshots();

    // আগে StreamZip ছিল: দুটো stream-ই নতুন খবর না দিলে তালিকা বদলাত না, তাই নতুন মেসেজ এলেও
    // তালিকা আটকে থাকত। এখন যেকোনো একটা বদলালেই সাথে সাথে নতুন তালিকা (combineLatest)।
    QuerySnapshot? lastChats, lastFriends;
    StreamSubscription? subA, subB;
    late final StreamController<List<dynamic>> controller;
    void emit() {
      if (lastChats != null && lastFriends != null) controller.add(_combine(lastChats!, lastFriends!));
    }

    controller = StreamController<List<dynamic>>(
      onListen: () {
        subA = chatsStream.listen((s) {
          lastChats = s;
          emit();
        }, onError: controller.addError);
        subB = friendsStream.listen((s) {
          lastFriends = s;
          emit();
        }, onError: controller.addError);
      },
      onCancel: () async {
        await subA?.cancel();
        await subB?.cancel();
      },
    );
    return controller.stream;
  }

  List<dynamic> _combine(QuerySnapshot chatsSnap, QuerySnapshot friendsSnap) {
    {
      final chatDocs = chatsSnap.docs;
      final friendDocs = friendsSnap.docs;

      final chatParticipantIds = <String>{};
      for (var chatDoc in chatDocs) {
        final participants = List<String>.from(chatDoc['participants'] ?? []);
        final otherUserId = participants.firstWhere((id) => id != currentUser!.uid, orElse: () => '');
        if (otherUserId.isNotEmpty) {
          chatParticipantIds.add(otherUserId);
        }
      }

      final friendsWithoutChats = friendDocs.where((friendDoc) {
        return !chatParticipantIds.contains(friendDoc.id);
      }).toList();

      List<dynamic> combinedList = [];
      combinedList.addAll(chatDocs);
      combinedList.addAll(friendsWithoutChats);
      // সব নাম/ছবি একসাথে আগেই আনা (একটা একটা করে নয়)
      UserProfileCache.prefetch([...chatParticipantIds, ...friendsWithoutChats.map((d) => d.id)]);
      return combinedList;
    }
  }

  Widget _buildBotTile(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.25)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        leading: Stack(
          children: [
            CircleAvatar(
              backgroundColor: Colors.teal.shade700,
              radius: 22,
              child: const Icon(Icons.smart_toy_rounded, color: Colors.white, size: 24),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: Colors.greenAccent.shade700,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            ),
          ],
        ),
        title: Row(
          children: [
            const Text(
              'StudyMate Bot',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.teal,
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text(
                'BOT',
                style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        subtitle: Text(trx('🤖 Smart study assistant (quiz, routine & study guide)', '🤖 স্মার্ট স্টাডি অ্যাসিস্ট্যান্ট (কুইজ, রুটিন ও স্টাডি গাইড)'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
          ),
        ),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: Colors.grey),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BotChatScreen()),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (currentUser == null) {
      return widget.isEmbedded
          ? Center(child: Text(trx('Please log in to see conversations.', 'চ্যাট দেখতে লগইন করুন।')))
          : Scaffold(body: Center(child: Text(trx('Please log in to see conversations.', 'চ্যাট দেখতে লগইন করুন।'))));
    }

    final bodyContent = StreamBuilder<List<dynamic>>(
        stream: _combinedStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final all = snapshot.hasData ? List.from(snapshot.data!) : [];
          for (final it in all) {
            if (it.reference.path.startsWith('chats/')) _markDelivered(it.id, it.data() as Map<String, dynamic>);
          }
          bool archivedItem(dynamic it) => it.reference.path.startsWith('chats/') && _isArchived(it.data() as Map<String, dynamic>);
          final archivedCount = all.where(archivedItem).length;
          final items = all.where((it) => _showArchived ? archivedItem(it) : !archivedItem(it)).toList();

          // Sort items: Pinned > Unread > Recent Chats > Friends without chats
          items.sort((a, b) {
            final aData = a.data() as Map<String, dynamic>;
            final bData = b.data() as Map<String, dynamic>;

            final bool aIsPinned = (aData['pinnedBy'] as Map<String, dynamic>?)?[currentUser!.uid] ?? false;
            final bool bIsPinned = (bData['pinnedBy'] as Map<String, dynamic>?)?[currentUser!.uid] ?? false;

            if (aIsPinned && !bIsPinned) return -1;
            if (!aIsPinned && bIsPinned) return 1;

            final int aUnread = aData['unreadCount']?[currentUser!.uid] ?? 0;
            final int bUnread = bData['unreadCount']?[currentUser!.uid] ?? 0;

            if (aUnread > 0 && bUnread == 0) return -1;
            if (aUnread == 0 && bUnread > 0) return 1;

            final Timestamp? aTimestamp = aData['lastMessageTimestamp'];
            final Timestamp? bTimestamp = bData['lastMessageTimestamp'];

            if (aTimestamp != null && bTimestamp != null) {
              return bTimestamp.compareTo(aTimestamp);
            }
            if (aTimestamp != null) return -1; // a is a chat, b is a friend
            if (bTimestamp != null) return 1;  // b is a chat, a is a friend

            return 0; // Both are friends without chats
          });

          final head = <Widget>[
            if (!_showArchived) _buildBotTile(context),
            if (archivedCount > 0 || _showArchived)
              ListTile(
                dense: true,
                leading: Icon(_showArchived ? Icons.arrow_back_rounded : Icons.archive_outlined),
                title: Text(_showArchived
                    ? trx('Back to chats', 'সব চ্যাটে ফিরুন')
                    : trx('Archived chats ($archivedCount)', 'আর্কাইভ করা চ্যাট (${LanguageManager.toBnDigits('$archivedCount')})')),
                onTap: () => setState(() => _showArchived = !_showArchived),
              ),
          ];
          return ListView.builder(
            itemCount: items.length + head.length,
            itemBuilder: (context, index) {
              if (index < head.length) return head[index];
              final item = items[index - head.length];
              final itemData = item.data() as Map<String, dynamic>;

              // Check if it's a chat or just a friend document
              if (item.reference.path.startsWith('chats/')) {
                final chatId = item.id;
                final bool isGroupChat = itemData['isGroup'] ?? false;
                if (isGroupChat) {
                  return _buildGroupConversationTile(context, chatId, itemData);
                } else {
                  return _buildOneOnOneConversationTile(context, chatId, itemData);
                }
              } else {
                // This is a friend document without an existing chat
                return _buildFriendTile(context, item.id);
              }
            },
          );
        },
      );

    if (widget.isEmbedded) {
      return bodyContent;
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(trx('Study Chat', 'স্টাডি চ্যাট'), style: const TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: bodyContent,
    );
  }

  Future<void> _togglePinChat(String chatId, bool isCurrentlyPinned) async {
    if (currentUser == null) return;
    await FirebaseFirestore.instance.collection('chats').doc(chatId).set({
      'pinnedBy': {
        currentUser!.uid: !isCurrentlyPinned,
      }
    }, SetOptions(merge: true));
  }

  Widget _buildGroupConversationTile(BuildContext context, String chatId, Map<String, dynamic> chatData) {
    final groupName = chatData['groupName'] ?? 'Unnamed Group';
    final lastMessage = chatData['lastMessage'] ?? 'No messages yet.';
    final timestamp = (chatData['lastMessageTimestamp'] as Timestamp?)?.toDate();
    final timeString = timestamp != null ? DateFormat('h:mm a').format(timestamp) : '';
    final groupPhotoUrl = chatData['groupPhotoUrl'] as String?;
    final bool isPinned = (chatData['pinnedBy'] as Map<String, dynamic>?)?[currentUser!.uid] ?? false;
    final int unreadCount = chatData['unreadCount']?[currentUser!.uid] ?? 0;
    final bool isUnread = unreadCount > 0;

    return ListTile(
      onLongPress: () => _chatMenu(chatId, chatData),
      leading: CircleAvatar(
        backgroundImage: groupPhotoUrl != null ? CachedNetworkImageProvider(groupPhotoUrl) : null,
        child: groupPhotoUrl == null ? const Icon(Icons.groups_rounded) : null,
      ),
      title: Text(
        groupName,
        style: TextStyle(
          fontWeight: isUnread ? FontWeight.w900 : FontWeight.bold,
          color: isUnread ? Theme.of(context).colorScheme.primary : null,
        )
      ),
      subtitle: Text(
        lastMessage,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: isUnread ? FontWeight.bold : FontWeight.normal,
          color: isUnread ? Theme.of(context).colorScheme.onSurface : Colors.grey,
        ),
      ),
      trailing: _buildTrailingWidget(timeString, isPinned, unreadCount),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChatScreen(
              chatId: chatId,
              chatName: groupName,
              isGroupChat: true, // receiverId is not needed for group chats
            ),
          ),
        );
      },
    );
  }

  Color _getStatusColor(Map<String, dynamic> userData) {
    final lastSeenTimestamp = userData['lastSeen'] as Timestamp?;
    if (lastSeenTimestamp == null) {
      return Colors.red;
    }
    final lastSeen = lastSeenTimestamp.toDate();
    final difference = DateTime.now().difference(lastSeen);

    if (difference.inMinutes >= 10) {
      return Colors.red;
    }

    final appActive = userData['appActive'] as bool? ?? false;
    if (appActive && difference.inMinutes < 2) {
      return Colors.green;
    }

    return Colors.amber;
  }

  Widget _buildOneOnOneConversationTile(BuildContext context, String chatId, Map<String, dynamic> chatData) {
    final List<dynamic> participants = chatData['participants'] ?? [];
    final otherUserId = participants.firstWhere((id) => id != currentUser!.uid, orElse: () => '');
    final bool isPinned = (chatData['pinnedBy'] as Map<String, dynamic>?)?[currentUser!.uid] ?? false;
    final int unreadCount = chatData['unreadCount']?[currentUser!.uid] ?? 0;
    final bool isUnread = unreadCount > 0;

    if (otherUserId.isEmpty) return const SizedBox.shrink();

    return FutureBuilder<Map<String, dynamic>>(
      future: UserProfileCache.get(otherUserId),
      initialData: UserProfileCache.peek(otherUserId),
      builder: (context, userSnapshot) {
        // নাম না এলেও শেষ মেসেজসহ সারিটা সাথে সাথে দেখাই
        final userData = userSnapshot.data ?? const <String, dynamic>{};
        final nicknames = chatData['nicknames'] as Map<String, dynamic>? ?? {};
        final receiverNickname = nicknames[otherUserId] as String?;
        final receiverName = receiverNickname ?? (userData['displayName'] ?? 'Study Buddy');
        final lastMessage = chatData['lastMessage'] ?? 'No messages yet.';
        final timestamp = (chatData['lastMessageTimestamp'] as Timestamp?)?.toDate();
        final timeString = timestamp != null ? DateFormat('h:mm a').format(timestamp) : '';
        final statusColor = _getStatusColor(userData);

        return ListTile(
          onLongPress: () => _chatMenu(chatId, chatData),
          leading: Stack(
            children: [
              Builder(builder: (_) {
                final img = avatarImageProvider(userData['photoUrl'] as String?);
                return CircleAvatar(backgroundImage: img, child: img == null ? const Icon(Icons.person) : null);
              }),
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
                  ),
                ),
              ),
            ],
          ),
          title: Text(
            receiverName,
            style: TextStyle(
              fontWeight: isUnread ? FontWeight.w900 : FontWeight.bold,
              color: isUnread ? Theme.of(context).colorScheme.primary : null,
            )
          ),
          subtitle: Text(
            lastMessage,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: isUnread ? FontWeight.bold : FontWeight.normal,
              color: isUnread ? Theme.of(context).colorScheme.onSurface : Colors.grey,
            ),
          ),
          trailing: _buildTrailingWidget(timeString, isPinned, unreadCount),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ChatScreen(
                  chatId: _getOneOnOneChatId(currentUser!.uid, otherUserId),
                  chatName: receiverName,
                  receiverId: otherUserId,
                  isGroupChat: false,
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildFriendTile(BuildContext context, String friendId) {
    return FutureBuilder<Map<String, dynamic>>(
      future: UserProfileCache.get(friendId),
      initialData: UserProfileCache.peek(friendId),
      builder: (context, userSnapshot) {
        final userData = userSnapshot.data ?? const <String, dynamic>{};
        final friendName = userData['displayName'] ?? 'Study Buddy';
        final statusColor = _getStatusColor(userData);

        return ListTile(
          leading: Stack(
            children: [
              Builder(builder: (_) {
                final img = avatarImageProvider(userData['photoUrl'] as String?);
                return CircleAvatar(backgroundImage: img, child: img == null ? const Icon(Icons.person_outline) : null);
              }),
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
                  ),
                ),
              ),
            ],
          ),
          title: Text(friendName, style: const TextStyle(fontWeight: FontWeight.w500)),
          subtitle: Text(trx('Tap to start a conversation', 'চ্যাট শুরু করতে চাপুন'), style: TextStyle(color: Colors.grey)),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ChatScreen(
                  chatId: _getOneOnOneChatId(currentUser!.uid, friendId),
                  chatName: friendName,
                  receiverId: friendId,
                  isGroupChat: false,
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTrailingWidget(String timeString, bool isPinned, int unreadCount) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          timeString,
          style: TextStyle(
            color: unreadCount > 0 ? Theme.of(context).colorScheme.primary : Colors.grey,
            fontSize: 12,
            fontWeight: unreadCount > 0 ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isPinned) const Icon(Icons.push_pin_rounded, size: 16, color: Colors.amber),
            if (isPinned && unreadCount > 0) const SizedBox(width: 6),
            if (unreadCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.redAccent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$unreadCount',
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                ),
              ),
          ],
        ),
      ],
    );
  }
}