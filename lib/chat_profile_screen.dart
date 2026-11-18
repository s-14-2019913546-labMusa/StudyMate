import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'social_hub_screen.dart';
import 'task_history_screen.dart';
import 'package:easy_localization/easy_localization.dart';
import 'chat_theme_manager.dart';
import 'language_manager.dart' show trx; // শুধু trx; .tr() এখানে easy_localization থেকে আসে
import 'study_chat/chat_pages.dart';
import 'widgets/avatar_image.dart';

class ChatProfileScreen extends StatefulWidget {
  final String chatId;
  final String receiverId;
  final String receiverName;

  const ChatProfileScreen({
    super.key,
    required this.chatId,
    required this.receiverId,
    required this.receiverName,
  });

  @override
  State<ChatProfileScreen> createState() => _ChatProfileScreenState();
}

class _ChatProfileScreenState extends State<ChatProfileScreen> {
  final _currentUser = FirebaseAuth.instance.currentUser;
  bool _isLoading = true;
  
  String? _receiverNickname;
  String _selectedTheme = 'default';
  bool _isMutedByMe = false;

  Map<String, dynamic> _receiverUserData = {};

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    if (_currentUser == null) return;
    try {
      // Load receiver detailed profile info
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(widget.receiverId).get();
      if (userDoc.exists && userDoc.data() != null) {
        _receiverUserData = userDoc.data()!;
      }

      // Load chat settings
      final chatDoc = await FirebaseFirestore.instance.collection('chats').doc(widget.chatId).get();
      if (chatDoc.exists && chatDoc.data() != null) {
        final chatData = chatDoc.data()!;
        final nicknames = chatData['nicknames'] as Map<String, dynamic>? ?? {};
        final theme = chatData['theme'] as String? ?? 'default';
        final blocked = chatData['blocked'] as Map<String, dynamic>? ?? {};

        setState(() {
          _receiverNickname = nicknames[widget.receiverId] as String?;
          _selectedTheme = theme;
          _isMutedByMe = blocked[_currentUser.uid] == true;
          _isLoading = false;
        });
      } else {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      debugPrint("Error loading chat settings: $e");
      setState(() => _isLoading = false);
    }
  }

  Future<void> _updateNickname(String? nickname) async {
    if (_currentUser == null) return;
    final cleanNickname = nickname?.trim();
    
    try {
      await FirebaseFirestore.instance.collection('chats').doc(widget.chatId).set({
        'nicknames': {
          widget.receiverId: (cleanNickname == null || cleanNickname.isEmpty) ? FieldValue.delete() : cleanNickname,
        }
      }, SetOptions(merge: true));

      setState(() {
        _receiverNickname = cleanNickname;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Nickname updated successfully!'.tr())),
        );
      }
    } catch (e) {
      debugPrint("Error updating nickname: $e");
    }
  }

  Future<void> _updateTheme(String themeId) async {
    try {
      await FirebaseFirestore.instance.collection('chats').doc(widget.chatId).set({
        'theme': themeId,
      }, SetOptions(merge: true));

      setState(() {
        _selectedTheme = themeId;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Chat theme updated!'.tr())),
        );
      }
    } catch (e) {
      debugPrint("Error updating theme: $e");
    }
  }

  Future<void> _toggleMute(bool value) async {
    if (_currentUser == null) return;
    try {
      await FirebaseFirestore.instance.collection('chats').doc(widget.chatId).set({
        'blocked': {
          _currentUser.uid: value,
        }
      }, SetOptions(merge: true));

      setState(() {
        _isMutedByMe = value;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(value ? 'Chat messages muted.'.tr() : 'Chat messages enabled.'.tr())),
        );
      }
    } catch (e) {
      debugPrint("Error toggling mute: $e");
    }
  }

  void _showNicknameDialog() {
    final textController = TextEditingController(text: _receiverNickname ?? '');
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Set Nickname'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
          content: TextField(
            controller: textController,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'Enter nickname...'.tr(),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel'.tr()),
            ),
            TextButton(
              onPressed: () {
                _updateNickname(null);
                Navigator.pop(context);
              },
              child: Text('Clear'.tr(), style: const TextStyle(color: Colors.red)),
            ),
            ElevatedButton(
              onPressed: () {
                _updateNickname(textController.text);
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text('Save'.tr()),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: Text('Chat Settings'.tr())),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final photoUrl = _receiverUserData['photoUrl'] as String?;
    ImageProvider? avatarImage;
    if (photoUrl != null && photoUrl.isNotEmpty) {
      avatarImage = avatarImageProvider(photoUrl);
    }

    final displayTitleName = _receiverNickname ?? widget.receiverName;

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
        title: Text('Chat Settings'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Avatar and Name
              Center(
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 50,
                      backgroundImage: avatarImage,
                      child: avatarImage == null ? const Icon(Icons.person, size: 50) : null,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      displayTitleName,
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                      textAlign: TextAlign.center,
                    ),
                    if (_receiverNickname != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        '(${widget.receiverName})',
                        style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 32),

              // Options Group
              Text(
                'Customize'.tr(),
                style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                elevation: 0,
                color: isDark ? Colors.grey[900] : Colors.grey[100],
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(Icons.edit_note_rounded, color: theme.colorScheme.primary),
                      title: Text('Set Nickname'.tr(), style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: Text(_receiverNickname ?? 'Add nickname for this chat'.tr(), style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                      onTap: _showNicknameDialog,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: Icon(Icons.palette_outlined, color: theme.colorScheme.primary),
                      title: Text('Change Theme'.tr(), style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: Text(_selectedTheme.toUpperCase().tr(), style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                      onTap: () => ChatThemeManager.showThemeSelector(context, _selectedTheme, _updateTheme),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Privacy Group
              Text(
                'Privacy & Support'.tr(),
                style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                elevation: 0,
                color: isDark ? Colors.grey[900] : Colors.grey[100],
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(Icons.perm_media_outlined, color: theme.colorScheme.primary),
                      title: Text(trx('Media, files & links', 'ছবি, ফাইল ও লিংক'), style: const TextStyle(fontWeight: FontWeight.w500)),
                      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                      onTap: () => Navigator.push(
                          context, MaterialPageRoute(builder: (_) => ChatMediaScreen(chatId: widget.chatId, title: widget.receiverName))),
                    ),
                    const Divider(height: 1),
                    // নোটিফিকেশন বন্ধ (মেসেজ আসবে, শুধু শব্দ/নোটিফিকেশন হবে না)
                    StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                      stream: FirebaseFirestore.instance.collection('chats').doc(widget.chatId).snapshots(),
                      builder: (context, snap) {
                        final uid = FirebaseAuth.instance.currentUser?.uid;
                        final muted = (snap.data?.data()?['notifMutedBy'] as Map?)?[uid] == true;
                        return SwitchListTile(
                          secondary: Icon(Icons.notifications_paused_outlined, color: theme.colorScheme.primary),
                          title: Text(trx('Mute notifications', 'নোটিফিকেশন বন্ধ'), style: const TextStyle(fontWeight: FontWeight.w500)),
                          subtitle: Text(trx('Messages still arrive, just silently', 'মেসেজ আসবে, শুধু নোটিফিকেশন আসবে না'),
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                          value: muted,
                          activeThumbColor: theme.colorScheme.primary,
                          onChanged: (v) => FirebaseFirestore.instance
                              .collection('chats')
                              .doc(widget.chatId)
                              .update({'notifMutedBy.$uid': v ? true : FieldValue.delete()}),
                        );
                      },
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: Icon(Icons.block_rounded, color: theme.colorScheme.primary),
                      title: Text(trx('Block messages', 'মেসেজ বন্ধ (ব্লক)'), style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: Text('Turn off messaging for this contact'.tr(), style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                      value: _isMutedByMe,
                      onChanged: _toggleMute,
                      activeThumbColor: theme.colorScheme.primary,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.flag_outlined, color: Colors.orange),
                      title: Text(trx('Report', 'রিপোর্ট করুন'), style: const TextStyle(fontWeight: FontWeight.w500)),
                      onTap: () => reportContent(context, chatId: widget.chatId, reportedUid: widget.receiverId),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: Icon(Icons.account_circle_outlined, color: theme.colorScheme.primary),
                      title: Text('View Profile'.tr(), style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: Text('Visit real profile & academic details'.tr(), style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => FriendDetailsScreen(
                              friendId: widget.receiverId,
                              friendName: widget.receiverName,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),

              // Tasks Section Button
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TaskHistoryScreen(
                        userId: widget.receiverId,
                        userName: _receiverNickname ?? widget.receiverName,
                        isFriendView: true,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.task_alt_rounded),
                label: Text('View Tasks List'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: theme.colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  elevation: 2,
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}
