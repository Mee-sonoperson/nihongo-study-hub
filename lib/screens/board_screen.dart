// =============================================================================
// board_screen.dart - クラス掲示板(Lesson ごと)
//
//   ・オンデマンド動画を見て、質問(Question)やコメント(Comment)を書く
//   ・自分の録音・発表を「クラスに共有」して、友だちが聞いてコメントする
//   ・返信(Reply)ができる。先生の投稿には「Teacher」の印が付く
//   ・見られるのはログインした履修者だけ。名前はニックネームで表示
//   ・先生は投稿を非表示にできる。学生は自分の投稿を消せる
//   ・Lesson ごとに使い方を変えられる(教材入力シート lessons の boardMode / boardPrompt)
//       free     : 質問・コメント・録音、どれでも
//       write    : 動画の感想などを書く(コメントだけ)
//       speak    : 掲示板の中で録音して投稿する
//       question : 先生の質問を一番上に固定し、学生はコメントで答える
// =============================================================================

import 'dart:typed_data';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import '../app_data.dart';
import '../helpers.dart';
import 'flow_screens.dart' show Sound;

/// モードごとの決まった説明(boardPrompt が空のときに使う)
String boardDefaultPrompt(String mode) {
  switch (mode) {
    case 'write':
      return 'Watch the video and write what you thought or noticed.';
    case 'speak':
      return 'Watch the video, then talk about it. Record your voice and share it with your class.';
    case 'question':
      return "Answer your teacher's question in the comments.";
    default:
      return '';
  }
}

String boardModeLabel(String mode) {
  switch (mode) {
    case 'write':
      return 'Write';
    case 'speak':
      return 'Speak';
    case 'question':
      return "Teacher's question";
    default:
      return 'Free';
  }
}

IconData boardModeIcon(String mode) {
  switch (mode) {
    case 'write':
      return Icons.edit_note_rounded;
    case 'speak':
      return Icons.record_voice_over_rounded;
    case 'question':
      return Icons.quiz_rounded;
    default:
      return Icons.forum_rounded;
  }
}

/// Lesson 画面に出す「Class board」への入口
class BoardEntryCard extends StatelessWidget {
  final Lesson lesson;
  const BoardEntryCard(this.lesson, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        child: ListTile(
          leading: const IconBox(Icons.forum_rounded, color: kSecondary),
          title: const Text('Class board',
              style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(
            lesson.boardPrompt.isNotEmpty
                ? '${boardModeLabel(lesson.boardMode)}: ${lesson.boardPrompt}'
                : lesson.boardMode == 'free'
                    ? 'Ask questions about the video, comment, and listen to classmates\' recordings'
                    : boardDefaultPrompt(lesson.boardMode),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => BoardScreen(lesson))),
        ),
      ),
    );
  }
}

class BoardScreen extends StatefulWidget {
  final Lesson lesson;
  const BoardScreen(this.lesson, {super.key});

  @override
  State<BoardScreen> createState() => _BoardScreenState();
}

class _BoardScreenState extends State<BoardScreen> {
  List<Map>? posts;
  bool loading = true;
  bool posting = false;
  String error = '';
  String kind = 'question';
  String playing = '';
  final textCtrl = TextEditingController();

  // speak モード: 掲示板の中で録音する
  final _recorder = AudioRecorder();
  bool recording = false;
  String recPath = '';
  Uint8List? recBytes;
  bool recPlaying = false;

  String get mode => widget.lesson.boardMode;

  /// 学生がこの Lesson で新しく書ける種類(先生はいつでも全部)
  bool get _isTeacher =>
      Provider.of<AppData>(context, listen: false).role == 'teacher';

  @override
  void initState() {
    super.initState();
    if (mode == 'write' || mode == 'question') kind = 'comment';
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _askNickname());
  }

  @override
  void dispose() {
    textCtrl.dispose();
    _recorder.dispose();
    Sound.stop();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = '';
    });
    final list = await context.read<AppData>().boardList(widget.lesson.id);
    if (!mounted) return;
    setState(() {
      loading = false;
      if (list == null) {
        error = 'Could not load the board. Check your internet.';
      } else {
        posts = list;
      }
    });
  }

  /// 初めて開いたときにニックネームを決めてもらう(先生は本名)
  Future<void> _askNickname({bool force = false}) async {
    final data = context.read<AppData>();
    if (data.role == 'teacher') return;
    if (data.nickname.isNotEmpty && !force) return;
    final ctrl = TextEditingController(text: data.nickname);
    final name = await showDialog<String>(
      context: context,
      barrierDismissible: data.nickname.isNotEmpty,
      builder: (ctx) => AlertDialog(
        title: const Text('Choose a nickname'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                'Classmates will see this name on the board. Your teacher can see who you are.'),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              maxLength: 20,
              autofocus: true,
              decoration: const InputDecoration(
                  labelText: 'Nickname', hintText: 'e.g. Sakura'),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () {
              if (ctrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, ctrl.text.trim());
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) await data.setNickname(name);
  }

  Future<void> _post({String parentId = '', String? text}) async {
    final t = (text ?? textCtrl.text).trim();
    if (t.isEmpty) return;
    setState(() => posting = true);
    final err = await context.read<AppData>().boardPost(
          lessonId: widget.lesson.id,
          kind: parentId.isEmpty ? kind : 'reply',
          text: t,
          parentId: parentId,
        );
    if (!mounted) return;
    setState(() => posting = false);
    if (err != null) {
      showMessage(context, err);
      return;
    }
    if (text == null) textCtrl.clear();
    _load();
  }

  Future<void> _reply(Map post) async {
    final ctrl = TextEditingController();
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Reply to ${post['nickname']}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              maxLength: 1000,
              decoration: const InputDecoration(hintText: 'Write a reply'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              icon: const Icon(Icons.send_rounded),
              label: const Text('Reply'),
            ),
          ],
        ),
      ),
    );
    if (text != null && text.trim().isNotEmpty) {
      await _post(parentId: '${post['id']}', text: text);
    }
  }

  /// 自分の録音を選んでクラスに共有する
  Future<void> _shareRecording() async {
    final data = context.read<AppData>();
    final mine = data.submissions.where((s) => s.fileType == 'audio').toList();
    if (mine.isEmpty) {
      showMessage(context,
          'You have no recordings yet. Record in Role-play or Presentation first.');
      return;
    }
    final msgCtrl = TextEditingController();
    Submission? chosen;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
              16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Share a recording with your class',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final s in mine)
                      RadioListTile<String>(
                        value: s.id,
                        groupValue: chosen?.id,
                        onChanged: (_) => setSheet(() => chosen = s),
                        title: Text(s.title),
                        subtitle: Text(
                            s.submittedAt.replaceFirst('T', ' ').split('.').first),
                      ),
                  ],
                ),
              ),
              TextField(
                controller: msgCtrl,
                maxLength: 300,
                decoration: const InputDecoration(
                    hintText: 'Message (optional): e.g. Please check my rhythm!'),
              ),
              FilledButton.icon(
                onPressed:
                    chosen == null ? null : () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.campaign_rounded),
                label: const Text('Share with my class'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || chosen == null || !mounted) return;
    setState(() => posting = true);
    final err = await data.boardPost(
      lessonId: widget.lesson.id,
      kind: 'recording',
      text: msgCtrl.text,
      submissionId: chosen!.id,
    );
    if (!mounted) return;
    setState(() => posting = false);
    if (err != null) {
      showMessage(context, err);
    } else {
      showMessage(context, 'Shared with your class');
      _load();
    }
  }

  // ---- speak モードの録音 ----
  Future<void> _startRec() async {
    if (!await _recorder.hasPermission()) {
      if (mounted) showMessage(context, 'Microphone permission is needed');
      return;
    }
    await Sound.stop();
    await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc),
        path: 'board_${widget.lesson.id}.m4a');
    setState(() {
      recording = true;
      recBytes = null;
      recPath = '';
    });
  }

  Future<void> _stopRec() async {
    final path = await _recorder.stop();
    Uint8List? bytes;
    if (path != null) {
      try {
        bytes = await XFile(path).readAsBytes();
      } catch (e) {
        debugPrint('read board recording error: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      recording = false;
      recPath = path ?? '';
      recBytes = bytes;
    });
    if (bytes == null) showMessage(context, 'Could not record. Please try again.');
  }

  Future<void> _listenRec() async {
    if (recPath.isEmpty) return;
    setState(() => recPlaying = true);
    await Sound.playRecording(recPath);
    if (mounted) setState(() => recPlaying = false);
  }

  Future<void> _postRecording() async {
    final bytes = recBytes;
    if (bytes == null) return;
    final data = context.read<AppData>();
    setState(() => posting = true);
    final sid = data.studentId.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
    final ext = recPath.endsWith('.m4a') && !kIsWeb ? 'm4a' : 'webm';
    final subId = await data.addSubmission(
      assignmentId: '',
      title: 'Class board: ${widget.lesson.title}',
      fileName:
          '${sid.isEmpty ? '' : '${sid}_'}board_${widget.lesson.id}_${DateTime.now().millisecondsSinceEpoch}.$ext',
      bytes: bytes,
      note: 'Shared on the class board',
    );
    final err = await data.boardPost(
      lessonId: widget.lesson.id,
      kind: 'recording',
      text: textCtrl.text.trim(),
      submissionId: subId,
    );
    if (!mounted) return;
    setState(() => posting = false);
    if (err != null) {
      showMessage(context, err);
      return;
    }
    textCtrl.clear();
    setState(() {
      recBytes = null;
      recPath = '';
    });
    showMessage(context, 'Shared with your class');
    _load();
  }

  Future<void> _play(Map post) async {
    final id = '${post['id']}';
    if (playing == id) {
      await Sound.stop();
      setState(() => playing = '');
      return;
    }
    setState(() => playing = id);
    final audio = await context.read<AppData>().boardAudio(id);
    if (!mounted) return;
    if (audio == null) {
      setState(() => playing = '');
      showMessage(context, 'Could not load the recording.');
      return;
    }
    await Sound.playBytes(audio['bytes']);
    if (mounted) setState(() => playing = '');
  }

  Future<void> _hide(Map post) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(post['mine'] == true ? 'Delete your post?' : 'Hide this post?'),
        content: Text(post['mine'] == true
            ? 'It will be removed from the board.'
            : 'Students will no longer see it. You can show it again in the board tab of the record sheet.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(post['mine'] == true ? 'Delete' : 'Hide')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final ok = await context.read<AppData>().boardHide('${post['id']}');
    if (!mounted) return;
    showMessage(context, ok ? 'Done' : 'Could not connect');
    if (ok) _load();
  }

  String get _promptText => widget.lesson.boardPrompt.isNotEmpty
      ? widget.lesson.boardPrompt
      : boardDefaultPrompt(mode);

  String get _hint {
    if (_isTeacher && kind == 'question') return 'Ask your students a question';
    switch (mode) {
      case 'write':
        return 'Write your thoughts about the video';
      case 'question':
        return 'Write your answer or comment';
      default:
        return kind == 'question'
            ? 'What was difficult in the video?'
            : 'Share what you learned or noticed';
    }
  }

  Widget _promptCard() {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(boardModeIcon(mode), color: scheme.onPrimaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      mode == 'question'
                          ? "Teacher's question"
                          : 'Task from your teacher',
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: scheme.onPrimaryContainer)),
                  const SizedBox(height: 6),
                  Text(_promptText,
                      style: TextStyle(
                          fontSize: 16, color: scheme.onPrimaryContainer)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _speakComposer() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: recording
                    ? FilledButton.styleFrom(backgroundColor: kRed)
                    : null,
                onPressed: posting ? null : (recording ? _stopRec : _startRec),
                icon: Icon(recording ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(recording
                    ? 'Stop'
                    : recBytes == null
                        ? 'Record'
                        : 'Record again'),
              ),
            ),
            if (recBytes != null && !recording) ...[
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: recPlaying ? null : _listenRec,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Listen'),
              ),
            ],
          ],
        ),
        if (recording)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Recording… tap Stop when you finish.',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        const SizedBox(height: 8),
        TextField(
          controller: textCtrl,
          maxLength: 300,
          decoration: const InputDecoration(
              hintText: 'Message (optional): e.g. Please check my rhythm!'),
        ),
        Row(
          children: [
            TextButton.icon(
              onPressed: posting || recording ? null : _shareRecording,
              icon: const Icon(Icons.library_music_outlined),
              label: const Text('Choose a saved recording'),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: recBytes == null || posting || recording
                  ? null
                  : _postRecording,
              icon: posting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.campaign_rounded),
              label: const Text('Share'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final all = posts ?? [];
    final top = all.where((p) => '${p['parentId']}'.isEmpty).toList().reversed.toList();
    List<Map> repliesOf(Map p) =>
        all.where((r) => '${r['parentId']}' == '${p['id']}').toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('Class board · Lesson ${widget.lesson.number}'),
        actions: [
          if (data.role != 'teacher')
            IconButton(
              tooltip: 'Change nickname',
              icon: const Icon(Icons.badge_outlined),
              onPressed: () => _askNickname(force: true),
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: loading ? null : _load,
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              // ---- 先生からの課題・質問(一番上に固定) ----
              if (_promptText.isNotEmpty) _promptCard(),
              // ---- 書く ----
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: (mode == 'speak' && !_isTeacher)
                      ? _speakComposer()
                      : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_isTeacher || mode == 'free')
                      Wrap(spacing: 8, children: [
                        ChoiceChip(
                          label: const Text('Question'),
                          avatar: const Icon(Icons.help_outline, size: 18),
                          selected: kind == 'question',
                          onSelected: (_) => setState(() => kind = 'question'),
                        ),
                        ChoiceChip(
                          label: const Text('Comment'),
                          avatar: const Icon(Icons.chat_bubble_outline, size: 18),
                          selected: kind == 'comment',
                          onSelected: (_) => setState(() => kind = 'comment'),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      TextField(
                        controller: textCtrl,
                        minLines: 2,
                        maxLines: 5,
                        maxLength: 1000,
                        decoration: InputDecoration(
                          hintText: _hint,
                        ),
                      ),
                      Row(
                        children: [
                          if (_isTeacher || mode == 'free')
                          TextButton.icon(
                            onPressed: posting ? null : _shareRecording,
                            icon: const Icon(Icons.mic_rounded),
                            label: const Text('Share my recording'),
                          ),
                          const Spacer(),
                          FilledButton.icon(
                            onPressed: posting ? null : () => _post(),
                            icon: posting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white))
                                : const Icon(Icons.send_rounded),
                            label: const Text('Post'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // ---- 一覧 ----
              if (loading && posts == null)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (error.isNotEmpty)
                EmptyMessage(Icons.cloud_off_rounded, error)
              else if (top.isEmpty)
                EmptyMessage(
                    Icons.forum_outlined,
                    mode == 'speak'
                        ? 'No recordings yet. Be the first to share!'
                        : mode == 'free'
                            ? 'No posts yet. Be the first to ask a question!'
                            : 'No posts yet. Be the first to write!')
              else
                for (final p in top)
                  _PostCard(
                    post: p,
                    replies: repliesOf(p),
                    playing: playing,
                    canHide: (q) => q['mine'] == true || data.role == 'teacher',
                    onPlay: _play,
                    onReply: _reply,
                    onHide: _hide,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  final Map post;
  final List<Map> replies;
  final String playing;
  final bool Function(Map) canHide;
  final void Function(Map) onPlay;
  final void Function(Map) onReply;
  final void Function(Map) onHide;
  const _PostCard({
    required this.post,
    required this.replies,
    required this.playing,
    required this.canHide,
    required this.onPlay,
    required this.onReply,
    required this.onHide,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _line(context, post, big: true),
            for (final r in replies)
              Padding(
                padding: const EdgeInsets.only(left: 28, top: 10),
                child: _line(context, r),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => onReply(post),
                icon: const Icon(Icons.reply_rounded, size: 18),
                label: Text(replies.isEmpty ? 'Reply' : 'Reply (${replies.length})'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _line(BuildContext context, Map p, {bool big = false}) {
    final teacher = '${p['role']}' == 'teacher';
    final k = '${p['kind']}';
    final name = '${p['nickname']}';
    final text = '${p['text']}'.replaceFirst(RegExp(r"^'"), '');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: big ? 18 : 14,
          backgroundColor: teacher ? kFlame : kSecondary,
          child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  if (teacher) const Tag('Teacher', color: kFlame),
                  if (big && k == 'question') const Tag('Question', color: kPrimary),
                  if (big && k == 'recording') const Tag('Recording', color: kTeal),
                  Text('${p['at']}',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                ],
              ),
              if (text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(text, style: const TextStyle(height: 1.5)),
                ),
              if (p['hasAudio'] == true)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: OutlinedButton.icon(
                    onPressed: () => onPlay(p),
                    icon: Icon(playing == '${p['id']}'
                        ? Icons.stop_rounded
                        : Icons.play_arrow_rounded),
                    label: Text(playing == '${p['id']}' ? 'Stop' : 'Listen'),
                  ),
                ),
            ],
          ),
        ),
        if (canHide(p))
          IconButton(
            tooltip: p['mine'] == true ? 'Delete' : 'Hide',
            icon: Icon(Icons.more_vert, color: Colors.grey.shade600),
            onPressed: () => onHide(p),
          ),
      ],
    );
  }
}
