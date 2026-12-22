import 'group_challenge_card.dart';
import 'dart:io';
import 'language_manager.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'chat_theme_manager.dart';
import 'study_chat/chat_pages.dart';
import 'social_hub_screen.dart';
import 'user_profile_cache.dart';

class GroupDetailsScreen extends StatefulWidget {
  final String groupId;
  final String groupName;

  const GroupDetailsScreen({
    super.key,
    required this.groupId,
    required this.groupName,
  });

  @override
  State<GroupDetailsScreen> createState() => _GroupDetailsScreenState();
}

class _GroupDetailsScreenState extends State<GroupDetailsScreen> {
  final User? currentUser = FirebaseAuth.instance.currentUser;
  final TextEditingController _nameController = TextEditingController();
  bool _isUploading = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _changeGroupPhoto() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.gallery, imageQuality: 70);

    if (pickedFile == null) return;

    setState(() => _isUploading = true);

    try {
      final file = File(pickedFile.path);
      final ref = FirebaseStorage.instance
          .ref('group_photos')
          .child('${widget.groupId}.jpg');

      await ref.putFile(file);
      final downloadUrl = await ref.getDownloadURL();

      final chatRef = FirebaseFirestore.instance.collection('chats').doc(widget.groupId);
      await chatRef.update({'groupPhotoUrl': downloadUrl});

      await chatRef.collection('messages').add({
        'senderId': 'system',
        'content': '${currentUser!.displayName ?? 'Someone'} changed the group photo.',
        'timestamp': FieldValue.serverTimestamp(),
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
           SnackBar(content: Text('Group photo updated successfully!'.tr())),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(trx('Error updating photo: $e', 'ছবি বদলানো যায়নি: $e'))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isUploading = false);
      }
    }
  }

  // গ্রুপের নাম পরিবর্তন করার ডায়ালগ
  Future<void> _renameGroup(String currentName) async {
    _nameController.text = currentName;
    final String? newName = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(trx('Rename Group', 'গ্রুপের নাম বদলান')),
          content: TextField(
            controller: _nameController,
            decoration: const InputDecoration(
              hintText: 'Enter group name',
            ),
            textCapitalization: TextCapitalization.words,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(trx('Cancel', 'বাতিল')),
            ),
            ElevatedButton(
              onPressed: () {
                final text = _nameController.text.trim();
                if (text.isNotEmpty) {
                  Navigator.pop(context, text);
                }
              },
              child: Text(trx('Save', 'সেভ')),
            ),
          ],
        );
      },
    );

    if (newName != null && newName != currentName && currentUser != null) {
      try {
        final chatRef = FirebaseFirestore.instance.collection('chats').doc(widget.groupId);
        
        await chatRef.update({
          'groupName': newName,
        });

        await chatRef.collection('messages').add({
          'senderId': 'system',
          'content': '${currentUser!.displayName ?? 'Someone'} renamed the group to "$newName"',
          'timestamp': FieldValue.serverTimestamp(),
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(content: Text('Group renamed successfully!'.tr())),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(trx('Error renaming group: $e', 'গ্রুপের নাম বদলানো যায়নি: $e'))),
          );
        }
      }
    }
  }

  // নতুন মেম্বার অ্যাড করার অপশন (অ্যাডমিনদের জন্য)
  Future<void> _addMembers(List<String> currentParticipants) async {
    if (currentUser == null) return;

    // ইউজারের অ্যাকসেপ্টেড ফ্রেন্ড লিস্ট নিয়ে আসা
    final friendsSnap = await FirebaseFirestore.instance
        .collection('users')
        .doc(currentUser!.uid)
        .collection('friends')
        .where('status', isEqualTo: 'accepted')
        .get();

    final List<String> friendIds = friendsSnap.docs.map((d) => d.id).toList();
    // যারা অলরেডি গ্রুপে নাই তাদের ফিল্টার করা
    final List<String> nonMembers = friendIds.where((id) => !currentParticipants.contains(id)).toList();

    if (nonMembers.isEmpty) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(trx('Add Members', 'সদস্য যোগ')),
            content: Text(trx('All your friends are already in this group!', 'আপনার সব বন্ধু আগেই এই গ্রুপে আছে!')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(trx('OK', 'ঠিক আছে')),
              )
            ],
          ),
        );
      }
      return;
    }

    if (mounted) {
      showModalBottomSheet(
        context: context,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) {
          return StatefulBuilder(
            builder: (context, setModalState) {
              return Container(
                padding: const EdgeInsets.all(20),
                height: MediaQuery.of(context).size.height * 0.6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(trx('Add Friends to Group', 'গ্রুপে বন্ধু যোগ করুন'),
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: ListView.builder(
                        itemCount: nonMembers.length,
                        itemBuilder: (context, index) {
                          final friendId = nonMembers[index];
                          return FutureBuilder<Map<String, dynamic>>(
                            future: UserProfileCache.get(friendId),
                            initialData: UserProfileCache.peek(friendId),
                            builder: (context, userSnap) {
                              if (!userSnap.hasData) return const SizedBox.shrink();
                              final userData = userSnap.data ?? const <String, dynamic>{};
                              final name = userData['displayName'] ?? 'Study Buddy';
                              final email = userData['email'] ?? '';

                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                                  child: Text(name.isNotEmpty ? name[0].toUpperCase() : 'B'),
                                ),
                                title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
                                subtitle: Text(email),
                                trailing: ElevatedButton(
                                  onPressed: () async {
                                    Navigator.pop(ctx);
                                    await _executeAddMember(friendId, name);
                                  },
                                  child: Text(trx('Add', 'যোগ')),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );
    }
  }

  Future<void> _executeAddMember(String friendId, String friendName) async {
    try {
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(widget.groupId);
      
      // Add to participants list
      await chatRef.update({
        'participants': FieldValue.arrayUnion([friendId]),
        'unreadCount.$friendId': 0, // Set initial unread count
      });

      // Post system message
      await chatRef.collection('messages').add({
        'senderId': 'system',
        'content': '${currentUser!.displayName ?? 'Someone'} added $friendName to the group',
        'timestamp': FieldValue.serverTimestamp(),
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(trx('Added $friendName successfully!', '$friendName-কে যোগ করা হয়েছে!'))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(trx('Error adding member: $e', 'সদস্য যোগ করা যায়নি: $e'))),
        );
      }
    }
  }

  // মেম্বারকে অ্যাডমিন হিসেবে প্রমোট করা
  Future<void> _makeAdmin(String memberId, String memberName) async {
    try {
      final chatRef = FirebaseFirestore.instance.collection('chats').doc(widget.groupId);

      await chatRef.update({
        'admins': FieldValue.arrayUnion([memberId]),
      });

      await chatRef.collection('messages').add({
        'senderId': 'system',
        'content': '${currentUser!.displayName ?? 'Someone'} made $memberName an Admin',
        'timestamp': FieldValue.serverTimestamp(),
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(trx('$memberName is now an Admin!', '$memberName এখন অ্যাডমিন!'))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(trx('Error making admin: $e', 'অ্যাডমিন করা যায়নি: $e'))),
        );
      }
    }
  }

  // গ্রুপ থেকে মেম্বারকে বের করে দেওয়া
  Future<void> _removeMember(String memberId, String memberName) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove $memberName?'),
        content: Text('Are you sure you want to remove $memberName from this group?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(trx('Cancel', 'বাতিল')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: Text(trx('Remove', 'সরান'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        final chatRef = FirebaseFirestore.instance.collection('chats').doc(widget.groupId);

        await chatRef.update({
          'participants': FieldValue.arrayRemove([memberId]),
          'admins': FieldValue.arrayRemove([memberId]),
          'unreadCount.$memberId': FieldValue.delete(),
        });

        await chatRef.collection('messages').add({
          'senderId': 'system',
          'content': '${currentUser!.displayName ?? 'Someone'} removed $memberName from the group',
          'timestamp': FieldValue.serverTimestamp(),
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(trx('Removed $memberName from the group.', '$memberName-কে গ্রুপ থেকে সরানো হয়েছে।'))),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(trx('Error removing member: $e', 'সদস্য সরানো যায়নি: $e'))),
          );
        }
      }
    }
  }

  // গ্রুপ থেকে লিভ নেওয়া
  Future<void> _leaveGroup(List<String> participants, List<String> admins) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(trx('Leave Group?', 'গ্রুপ ছাড়বেন?')),
        content: Text(trx('Are you sure you want to leave this group? You will no longer receive messages.', 'গ্রুপ ছাড়লে আর মেসেজ পাবেন না। নিশ্চিত?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(trx('Cancel', 'বাতিল')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: Text(trx('Leave', 'ছাড়ুন'), style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true && currentUser != null) {
      try {
        final chatRef = FirebaseFirestore.instance.collection('chats').doc(widget.groupId);

        // যদি এই ইউজার লিভ নেওয়ার পর মেম্বার সংখ্যা ০ হয়ে যায়, তবে পুরো চ্যাট ডিলিট করা হবে
        if (participants.length <= 1) {
          await chatRef.delete();
          if (mounted) {
            Navigator.popUntil(context, (route) => route.isFirst);
            ScaffoldMessenger.of(context).showSnackBar(
               SnackBar(content: Text('You left and the group was deleted.'.tr())),
            );
          }
          return;
        }

        // যদি লিভ নেওয়া ইউজারটি একমাত্র অ্যাডমিন হয়, তবে অন্য কাউকে প্রমোট করা
        bool isLeavingAdmin = admins.contains(currentUser!.uid);
        if (isLeavingAdmin && admins.length == 1) {
          // প্রথম নন-লিভিং মেম্বারকে অ্যাডমিন হিসেবে সিলেক্ট করা
          final nextAdminId = participants.firstWhere((id) => id != currentUser!.uid);
          
          // মেম্বারের নাম বের করা নোটিফিকেশনের জন্য
          final userSnap = await FirebaseFirestore.instance.collection('users').doc(nextAdminId).get();
          final nextAdminName = (userSnap.data())?['displayName'] ?? 'Study Buddy';

          await chatRef.update({
            'admins': FieldValue.arrayUnion([nextAdminId]),
          });

          await chatRef.collection('messages').add({
            'senderId': 'system',
            'content': '$nextAdminName was promoted to Admin (Auto-promotion)',
            'timestamp': FieldValue.serverTimestamp(),
          });
        }

        // সিস্টেম মেসেজ আগে: বের হওয়ার পর সার্ভার আর লিখতে দেয় না
        await chatRef.collection('messages').add({
          'senderId': 'system',
          'content': '${currentUser!.displayName ?? 'Someone'} left the group',
          'timestamp': FieldValue.serverTimestamp(),
        });

        // এবার নিজের ডাটা সরানো
        await chatRef.update({
          'participants': FieldValue.arrayRemove([currentUser!.uid]),
          'admins': FieldValue.arrayRemove([currentUser!.uid]),
          'unreadCount.${currentUser!.uid}': FieldValue.delete(),
        });

        if (mounted) {
          Navigator.popUntil(context, (route) => route.isFirst);
          ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(content: Text('You left the group.'.tr())),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(trx('Error leaving group: $e', 'গ্রুপ থেকে বের হওয়া যায়নি: $e'))),
          );
        }
      }
    }
  }

  Future<void> _updateTheme(String themeId) async {
    try {
      await FirebaseFirestore.instance.collection('chats').doc(widget.groupId).set({
        'theme': themeId,
      }, SetOptions(merge: true));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
           SnackBar(content: Text('Group theme updated!'.tr())),
        );
      }
    } catch (e) {
      debugPrint("Error updating theme: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    if (currentUser == null) {
      return Scaffold(body: Center(child: Text(trx('Please login first', 'আগে লগইন করুন'))));
    }

    final theme = Theme.of(context);

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance.collection('chats').doc(widget.groupId).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (!snapshot.hasData || !snapshot.data!.exists) {
          return Scaffold(body: Center(child: Text(trx('Group does not exist or has been deleted.', 'গ্রুপটি নেই বা মুছে ফেলা হয়েছে।'))));
        }

        final data = snapshot.data!.data() as Map<String, dynamic>;
        final String groupName = data['groupName'] ?? widget.groupName;
        final List<String> participants = List<String>.from(data['participants'] ?? []);
        final List<String> admins = List<String>.from(data['admins'] ?? []);
        final bool isAdmin = admins.contains(currentUser!.uid);

        return Scaffold(
          backgroundColor: theme.colorScheme.surface,
          appBar: AppBar(
            backgroundColor: theme.colorScheme.surface,
            elevation: 0,
            title: Text(trx('Group Options', 'গ্রুপ অপশন'), style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Group Header (Name & Edit option)
                Container(
                  color: theme.colorScheme.primary.withValues(alpha: 0.05),
                  padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
                  child: Column(
                    children: [
                      AbsorbPointer( // This widget absorbs pointer events
                        absorbing: _isUploading,
                        child: Stack( // The Stack should be a child of AbsorbPointer
                          alignment: Alignment.bottomRight,
                          children: [
                            CircleAvatar(
                              radius: 44,
                              backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.1),
                              backgroundImage: data['groupPhotoUrl'] != null ? CachedNetworkImageProvider(data['groupPhotoUrl']) : null,
                              child: _isUploading
                                  ? const CircularProgressIndicator()
                                  : (data['groupPhotoUrl'] == null
                                      ? Text(
                                          groupName.isNotEmpty ? groupName[0].toUpperCase() : 'G',
                                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 32, color: theme.colorScheme.primary),
                                        )
                                      : null),
                            ),
                            if (isAdmin)
                              GestureDetector(
                                onTap: _changeGroupPhoto,
                                child: CircleAvatar(
                                  radius: 16,
                                  backgroundColor: theme.colorScheme.secondary,
                                  child: const Icon(
                                    Icons.edit_rounded,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              groupName,
                              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          if (isAdmin)
                            IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 20),
                              onPressed: () => _renameGroup(groupName),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${participants.length} Members',
                        style: const TextStyle(color: Colors.grey, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ), // AbsorbPointer and Column closed here
                ),

                const SizedBox(height: 8),

                // সাপ্তাহিক চ্যালেঞ্জ ও লিডারবোর্ড
                GroupChallengeCard(
                  groupId: widget.groupId,
                  participants: participants,
                  weeklyGoalMinutes: (data['weeklyGoalMinutes'] as num?)?.toInt(),
                  isAdmin: isAdmin,
                ),

                // Group Settings
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text(trx('Group Settings', 'গ্রুপ সেটিংস'), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: theme.colorScheme.primary)),
                ),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: theme.colorScheme.secondary.withValues(alpha: 0.1),
                    child: Icon(Icons.palette_rounded, color: theme.colorScheme.secondary),
                  ),
                  title: Text(trx('Group Theme', 'গ্রুপ থিম'), style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(trx('Change chat background for everyone', 'সবার জন্য চ্যাটের ব্যাকগ্রাউন্ড বদলান')),
                  trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                  onTap: () => ChatThemeManager.showThemeSelector(context, data['theme'] ?? 'default', _updateTheme),
                ),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: theme.colorScheme.secondary.withValues(alpha: 0.1),
                    child: Icon(Icons.perm_media_rounded, color: theme.colorScheme.secondary),
                  ),
                  title: Text(trx('Media, files & links', 'ছবি, ফাইল ও লিংক'), style: const TextStyle(fontWeight: FontWeight.bold)),
                  trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => ChatMediaScreen(chatId: widget.groupId, title: widget.groupName))),
                ),
                Builder(builder: (context) {
                  final uid = FirebaseAuth.instance.currentUser?.uid;
                  final muted = (data['notifMutedBy'] as Map?)?[uid] == true;
                  return SwitchListTile(
                    secondary: CircleAvatar(
                      backgroundColor: theme.colorScheme.secondary.withValues(alpha: 0.1),
                      child: Icon(Icons.notifications_paused_rounded, color: theme.colorScheme.secondary),
                    ),
                    title: Text(trx('Mute notifications', 'নোটিফিকেশন বন্ধ'), style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(trx('Messages still arrive, just silently', 'মেসেজ আসবে, শুধু নোটিফিকেশন আসবে না')),
                    value: muted,
                    onChanged: (v) => FirebaseFirestore.instance
                        .collection('chats')
                        .doc(widget.groupId)
                        .update({'notifMutedBy.$uid': v ? true : FieldValue.delete()}),
                  );
                }),
                const Divider(height: 16, thickness: 0.5),

                // Admin Action Menu
                if (isAdmin) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text(trx('Admin Tools', 'অ্যাডমিন টুল'), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: theme.colorScheme.primary)),
                  ),
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.1),
                      child: Icon(Icons.person_add_rounded, color: theme.colorScheme.primary),
                    ),
                    title: Text(trx('Add Members', 'সদস্য যোগ'), style: TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(trx('Invite your friends to this group', 'বন্ধুদের এই গ্রুপে আনুন')),
                    trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                    onTap: () => _addMembers(participants),
                  ),
                  const Divider(height: 16, thickness: 0.5),
                ],

                // Members List Header
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(trx('Group Members', 'গ্রুপের সদস্য'),
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      Text(
                        '${participants.length} total',
                        style: const TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ],
                  ),
                ),

                // Members list
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: participants.length,
                  itemBuilder: (context, index) {
                    if (index == 0) UserProfileCache.prefetch(participants.cast<String>()); // সবাইকে একসাথে
                    final memberId = participants[index];
                    final isMemberAdmin = admins.contains(memberId);
                    final isMe = memberId == currentUser!.uid;

                    return FutureBuilder<Map<String, dynamic>>(
                      future: UserProfileCache.get(memberId),
                      initialData: UserProfileCache.peek(memberId),
                      builder: (ctx, userSnap) {
                        if (!userSnap.hasData) return const SizedBox.shrink();
                        final userData = userSnap.data ?? const <String, dynamic>{};
                        final name = userData['displayName'] ?? 'Study Buddy';
                        final lastSeen = (userData['lastSeen'] as Timestamp?)?.toDate();
                        Color statusColor = Colors.red;
                        String statusText = 'Offline';
                        if (lastSeen != null) {
                          final difference = DateTime.now().difference(lastSeen);
                          if (difference.inMinutes < 10) {
                            final appActive = userData['appActive'] as bool? ?? false;
                            if (appActive && difference.inMinutes < 2) {
                              statusColor = Colors.green;
                              statusText = 'Online';
                            } else {
                              statusColor = Colors.amber;
                              statusText = 'Away';
                            }
                          }
                        }

                        return ListTile(
                          onTap: isMe
                              ? null
                              : () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => FriendProfileScreen(
                                        friendId: memberId,
                                        friendName: name,
                                      ),
                                    ),
                                  );
                                },
                          leading: Stack(
                            children: [
                              CircleAvatar(
                                child: Text(name.isNotEmpty ? name[0].toUpperCase() : 'B'),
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
                                    border: Border.all(
                                      color: Theme.of(context).scaffoldBackgroundColor,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          title: Text(
                            isMe ? '$name (You)' : name,
                            style: TextStyle(
                              fontWeight: isMe ? FontWeight.bold : FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            statusText,
                            style: TextStyle(color: statusColor == Colors.red ? Colors.grey : statusColor),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isMemberAdmin)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(trx('Admin', 'অ্যাডমিন'),
                                    style: TextStyle(
                                      color: theme.colorScheme.primary,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              if (isAdmin && !isMe)
                                PopupMenuButton<String>(
                                  icon: const Icon(Icons.more_vert_rounded),
                                  onSelected: (value) {
                                    if (value == 'make_admin') {
                                      _makeAdmin(memberId, name);
                                    } else if (value == 'remove') {
                                      _removeMember(memberId, name);
                                    }
                                  },
                                  itemBuilder: (context) => [
                                    if (!isMemberAdmin)
                                      PopupMenuItem(
                                        value: 'make_admin',
                                        child: Text(trx('Make Admin', 'অ্যাডমিন বানান')),
                                      ),
                                    PopupMenuItem(
                                      value: 'remove',
                                      child: Text(trx('Remove from Group', 'গ্রুপ থেকে সরান'), style: TextStyle(color: Colors.red)),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),

                const Divider(height: 32, thickness: 0.5),

                // Leave group button
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                  child: ElevatedButton.icon(
                    onPressed: () => _leaveGroup(participants, admins),
                    icon: const Icon(Icons.logout_rounded, color: Colors.white),
                    label: Text(trx('Leave Group', 'গ্রুপ ছাড়ুন'), style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.colorScheme.error,
                      minimumSize: const Size(double.infinity, 50),
                      elevation: 0,
                    ),
                  ),
                ),
                const SizedBox(height: 40),
              ],
            ),
          ),
        );
      },
    );
  }
}
