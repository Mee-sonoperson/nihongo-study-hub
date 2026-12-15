// =============================================================================
// flow_screens.dart - 1課の流れ(Lesson steps)
//
//   授業の画面に「Lesson steps」を表示し、ステップを順番にこなす。
//   ステップの種類(シートの steps タブの type):
//     listen       聞いてみよう(vocabulary の単語を音声で聞く)
//     video        オンデマンド視聴(lessons の動画と資料)
//     grammar      文法チェック(grammar タブの選択問題)
//     dialog       会話を聞く(dialog タブのセリフを順に再生)
//     roleplay     会話練習(A = 教科書の音声、B = 学生が録音して答える)
//     essay        作文(課題の作文画面を開く)
//     presentation 発表(課題の作文画面の Record タブを開く)
// =============================================================================

import 'dart:async';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app_data.dart';
import '../helpers.dart';
import 'essay_screen.dart';
import 'map_screen.dart' show LearningMapScreen;
import 'board_screen.dart' show BoardScreen, boardDefaultPrompt, boardModeIcon;

// -----------------------------------------------------------------------------
// 共通の小さな道具
// -----------------------------------------------------------------------------

/// ステップの種類ごとのアイコンと名前
IconData stepIcon(String type) {
  switch (type) {
    case 'listen':
      return Icons.hearing_rounded;
    case 'practice':
      return Icons.style_rounded;
    case 'wordtest':
      return Icons.quiz_rounded;
    case 'video':
      return Icons.play_circle_outline_rounded;
    case 'grammar':
      return Icons.rule_rounded;
    case 'dialog':
      return Icons.forum_outlined;
    case 'roleplay':
      return Icons.record_voice_over_rounded;
    case 'essay':
      return Icons.edit_note_rounded;
    case 'presentation':
      return Icons.mic_rounded;
  }
  return Icons.circle_outlined;
}

String stepTypeLabel(String type) {
  switch (type) {
    case 'listen':
      return 'Listen';
    case 'practice':
      return 'Word practice';
    case 'wordtest':
      return 'Word test';
    case 'video':
      return 'Video';
    case 'grammar':
      return 'Grammar check';
    case 'dialog':
      return 'Conversation';
    case 'roleplay':
      return 'Role-play';
    case 'essay':
      return 'Writing';
    case 'presentation':
      return 'Presentation';
  }
  return type;
}

/// Google ドライブの共有リンクを、そのまま再生できる URL に変える
String playableUrl(String url) {
  final u = url.trim();
  final m = RegExp(r'drive\.google\.com/(?:file/d/|open\?id=|uc\?(?:export=\w+&)?id=)([\w-]+)')
      .firstMatch(u);
  if (m != null) {
    return 'https://drive.usercontent.google.com/download?id=${m[1]}&export=download';
  }
  return u;
}

/// リンクを開く(YouTube・ドライブなど)
Future<void> openLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null ||
      url.trim().isEmpty ||
      !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    if (context.mounted) showMessage(context, 'Could not open the link.');
  }
}

/// 音声の再生(1つずつ。終わるまで待てる)
class Sound {
  static final AudioPlayer _player = AudioPlayer();
  static Completer<void>? _waiting;

  /// URL の音声を再生して、終わるまで待つ
  static Future<void> playUrl(String url) =>
      _play(UrlSource(playableUrl(url)));

  /// 自分の録音を再生(Web は blob: URL、スマホはファイル)
  static Future<void> playRecording(String path) => _play(
      kIsWeb || path.startsWith('blob:') || path.startsWith('http')
          ? UrlSource(path)
          : DeviceFileSource(path));

  /// サーバーから取った録音(バイト列)を再生
  static Future<void> playBytes(Uint8List bytes) => _play(BytesSource(bytes));

  static Future<void> _play(Source src) async {
    await stop();
    final done = Completer<void>();
    _waiting = done;
    final sub = _player.onPlayerComplete.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    try {
      await _player.play(src);
    } catch (e) {
      debugPrint('audio error: $e');
      if (!done.isCompleted) done.complete();
    }
    await done.future.timeout(const Duration(minutes: 3), onTimeout: () {});
    await sub.cancel();
  }

  static Future<void> stop() async {
    final w = _waiting;
    if (w != null && !w.isCompleted) w.complete();
    await _player.stop();
  }
}

/// ステップの説明と「やり方の動画」
class _StepHeader extends StatelessWidget {
  final Map step;
  const _StepHeader(this.step);

  @override
  Widget build(BuildContext context) {
    final text = '${step['instructions'] ?? ''}';
    final video = '${step['videoUrl'] ?? ''}';
    if (text.isEmpty && video.isEmpty) return const SizedBox.shrink();
    return Card(
      color: kPrimary.withValues(alpha: 0.06),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (text.isNotEmpty)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline, color: kPrimary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(text,
                          style: const TextStyle(height: 1.5, fontSize: 14))),
                ],
              ),
            if (video.isNotEmpty) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => openLink(context, video),
                icon: const Icon(Icons.smart_display_outlined),
                label: const Text('How to do this step (video)'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 一番下の「終わった」ボタン
Widget _doneButton(BuildContext context, Map step,
    {String text = 'I finished this step', int? score, int? total}) {
  return Padding(
    padding: const EdgeInsets.only(top: 16),
    child: BigButton(
      text: text,
      icon: Icons.check_rounded,
      color: kGreen,
      onPressed: () async {
        await Sound.stop();
        if (!context.mounted) return;
        await context
            .read<AppData>()
            .completeStep('${step['id']}', score: score, total: total);
        if (context.mounted) Navigator.pop(context);
      },
    ),
  );
}

// =============================================================================
// 授業の画面に出す「Lesson steps」カード
// =============================================================================
class LessonStepsCard extends StatelessWidget {
  final String lessonId;
  const LessonStepsCard(this.lessonId, {super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final steps = data.stepsFor(lessonId);
    if (steps.isEmpty) return const SizedBox.shrink();
    final doneCount = steps.where(data.isStepDone).length;
    final nextIndex = steps.indexWhere((s) => !data.isStepDone(s));

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    const Icon(Icons.route_rounded, color: kPrimary),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Lesson steps',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                    ),
                    Text('$doneCount / ${steps.length} done',
                        style: TextStyle(
                            color: Colors.grey.shade700,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: steps.isEmpty ? 0 : doneCount / steps.length,
                    minHeight: 8,
                    color: kGreen,
                    backgroundColor: Colors.grey.shade200,
                  ),
                ),
              ),
              for (var i = 0; i < steps.length; i++)
                _StepTile(
                  step: steps[i],
                  number: i + 1,
                  done: data.isStepDone(steps[i]),
                  isNext: i == nextIndex,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  final Map step;
  final int number;
  final bool done;
  final bool isNext;
  const _StepTile(
      {required this.step,
      required this.number,
      required this.done,
      required this.isNext});

  @override
  Widget build(BuildContext context) {
    final type = '${step['type']}';
    final progress = context.read<AppData>().stepProgress('${step['id']}');
    final score = progress?['score'];
    return ListTile(
      leading: CircleAvatar(
        radius: 18,
        backgroundColor: done
            ? kGreen
            : (isNext ? kPrimary : Colors.grey.shade300),
        child: done
            ? const Icon(Icons.check, color: Colors.white, size: 20)
            : Text('$number',
                style: TextStyle(
                    color: isNext ? Colors.white : Colors.grey.shade700,
                    fontWeight: FontWeight.w700)),
      ),
      title: Text('${step['title']}',
          style: TextStyle(
              fontWeight: isNext ? FontWeight.w800 : FontWeight.w600)),
      subtitle: Row(
        children: [
          Icon(stepIcon(type), size: 14, color: Colors.grey.shade600),
          const SizedBox(width: 4),
          Text(stepTypeLabel(type),
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
          if (score != null) ...[
            const SizedBox(width: 8),
            Text('Score: $score / ${progress?['total'] ?? '?'}',
                style: const TextStyle(
                    fontSize: 12, color: kGreen, fontWeight: FontWeight.w700)),
          ],
        ],
      ),
      trailing: isNext
          ? const Tag('Next', color: kPrimary)
          : const Icon(Icons.chevron_right),
      onTap: () => openStep(context, step),
    );
  }
}

/// ステップを開く
void openStep(BuildContext context, Map step) {
  final type = '${step['type']}';
  if (!context.read<AppData>().lessonStarted('${step['lessonId']}')) {
    showMessage(context, 'Press "Start" at the top of the lesson first.');
    return;
  }
  if (type == 'essay' || type == 'presentation') {
    final id = '${step['assignmentId']}';
    if (context.read<AppData>().assignment(id) == null) {
      showMessage(context, 'The homework for this step is not set yet.');
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) =>
              EssayScreen(id, initialTab: type == 'presentation' ? 2 : 0)),
    );
    return;
  }
  Navigator.push(
      context, MaterialPageRoute(builder: (_) => StepScreen(step)));
}

// =============================================================================
// ステップの画面(種類ごとに中身が変わる)
// =============================================================================
class StepScreen extends StatelessWidget {
  final Map step;
  const StepScreen(this.step, {super.key});

  @override
  Widget build(BuildContext context) {
    final type = '${step['type']}';
    Widget body;
    switch (type) {
      case 'listen':
        body = _ListenStep(step);
        break;
      case 'practice':
        body = _PracticeStep(step);
        break;
      case 'wordtest':
        body = _WordTestStep(step);
        break;
      case 'video':
        body = _VideoStep(step);
        break;
      case 'grammar':
        body = _GrammarStep(step);
        break;
      case 'dialog':
        body = _DialogStep(step);
        break;
      case 'roleplay':
        body = _RoleplayStep(step);
        break;
      default:
        body = const EmptyMessage(Icons.help_outline, 'Unknown step type');
    }
    return PopScope(
      onPopInvokedWithResult: (_, __) => Sound.stop(),
      child: Scaffold(
        appBar: AppBar(title: Text('${step['title']}')),
        body: SafeArea(child: body),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 1. 聞いてみよう(新しい単語を聞く)
// -----------------------------------------------------------------------------
class _ListenStep extends StatefulWidget {
  final Map step;
  const _ListenStep(this.step);
  @override
  State<_ListenStep> createState() => _ListenStepState();
}

class _ListenStepState extends State<_ListenStep> {
  final shown = <String>{};
  String playing = '';

  Future<void> _play(VocabItem v) async {
    setState(() => playing = v.id);
    await Sound.playUrl(v.audioUrl);
    if (mounted) setState(() => playing = '');
  }

  @override
  Widget build(BuildContext context) {
    final words =
        context.watch<AppData>().vocabOfLesson('${widget.step['lessonId']}');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _StepHeader(widget.step),
        const SizedBox(height: 8),
        if (words.isEmpty)
          const EmptyMessage(Icons.hearing_disabled, 'No words yet'),
        for (final v in words)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  IconButton.filled(
                    iconSize: 30,
                    style: IconButton.styleFrom(
                        backgroundColor:
                            v.audioUrl.isEmpty ? Colors.grey.shade300 : kTeal),
                    onPressed: v.audioUrl.isEmpty ? null : () => _play(v),
                    icon: Icon(playing == v.id
                        ? Icons.graphic_eq_rounded
                        : Icons.volume_up_rounded),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: shown.contains(v.id)
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(v.word,
                                  style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700)),
                              if (v.reading.isNotEmpty)
                                Text(v.reading,
                                    style: TextStyle(
                                        color: Colors.grey.shade700)),
                              Text(v.meaning,
                                  style: const TextStyle(
                                      color: kPrimary,
                                      fontWeight: FontWeight.w600)),
                            ],
                          )
                        : Text(
                            v.audioUrl.isEmpty
                                ? '(No audio yet)'
                                : 'Listen. What does it mean?',
                            style: TextStyle(color: Colors.grey.shade600)),
                  ),
                  TextButton(
                    onPressed: () => setState(() => shown.contains(v.id)
                        ? shown.remove(v.id)
                        : shown.add(v.id)),
                    child: Text(shown.contains(v.id) ? 'Hide' : 'Show'),
                  ),
                ],
              ),
            ),
          ),
        _doneButton(context, widget.step),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 単語の練習(カードをめくる)
//   表 = 単語(音声つき)→ めくると読み・意味。「Got it」「Not yet」で分ける
//   Not yet のカードは最後にもう一度出る。全部 Got it になったら終わり
// -----------------------------------------------------------------------------
class _PracticeStep extends StatefulWidget {
  final Map step;
  const _PracticeStep(this.step);
  @override
  State<_PracticeStep> createState() => _PracticeStepState();
}

class _PracticeStepState extends State<_PracticeStep> {
  List<VocabItem> queue = [];
  int total = 0;
  int known = 0;
  int round = 1;
  bool flipped = false;
  bool meaningFirst = false; // 英語 → 日本語 で練習する
  final again = <VocabItem>[];
  bool started = false;

  void _reset(List<VocabItem> words) {
    queue = List.of(words)..shuffle();
    total = words.length;
    known = 0;
    round = 1;
    flipped = false;
    again.clear();
  }

  void _answer(bool ok) {
    final v = queue.removeAt(0);
    if (ok) {
      known++;
    } else {
      again.add(v);
    }
    if (queue.isEmpty && again.isNotEmpty) {
      queue = List.of(again)..shuffle();
      again.clear();
      round++;
    }
    setState(() => flipped = false);
  }

  @override
  Widget build(BuildContext context) {
    final words =
        context.watch<AppData>().vocabOfLesson('${widget.step['lessonId']}');
    if (words.isEmpty) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        _StepHeader(widget.step),
        const EmptyMessage(Icons.style_outlined, 'No words yet'),
      ]);
    }
    if (!started) {
      _reset(words);
      started = true;
    }

    // 全部おぼえた
    if (queue.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 30),
          const Icon(Icons.celebration_rounded, size: 72, color: kFlame),
          const SizedBox(height: 12),
          Text('You know all $total words!',
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(round == 1 ? 'Perfect in one round.' : 'It took $round rounds.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade700)),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () => setState(() => _reset(words)),
            icon: const Icon(Icons.replay),
            label: const Text('Practice again'),
          ),
          _doneButton(context, widget.step),
        ],
      );
    }

    final v = queue.first;
    final front = meaningFirst ? v.meaning : v.word;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (known == 0 && round == 1) _StepHeader(widget.step),
        Row(
          children: [
            Expanded(
              child: Text(
                  'Round $round · $known / $total known',
                  style: TextStyle(
                      color: Colors.grey.shade700,
                      fontWeight: FontWeight.w600)),
            ),
            TextButton.icon(
              onPressed: () => setState(() {
                meaningFirst = !meaningFirst;
                flipped = false;
              }),
              icon: const Icon(Icons.swap_horiz_rounded),
              label: Text(meaningFirst ? 'English → 日本語' : '日本語 → English'),
            ),
          ],
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: total == 0 ? 0 : known / total,
            minHeight: 8,
            color: kGreen,
            backgroundColor: Colors.grey.shade200,
          ),
        ),
        const SizedBox(height: 16),
        GestureDetector(
          onTap: () => setState(() => flipped = !flipped),
          child: Card(
            color: flipped ? kPrimary.withValues(alpha: 0.06) : null,
            child: SizedBox(
              height: 260,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(front,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 32, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    if (!flipped)
                      Text('Tap to see the answer',
                          style: TextStyle(color: Colors.grey.shade600))
                    else ...[
                      if (meaningFirst)
                        Text(v.word,
                            style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                color: kPrimary)),
                      if (v.reading.isNotEmpty)
                        Text(v.reading,
                            style: TextStyle(
                                fontSize: 18, color: Colors.grey.shade700)),
                      if (!meaningFirst)
                        Text(v.meaning,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: kPrimary)),
                    ],
                    if (v.audioUrl.isNotEmpty && (flipped || !meaningFirst))
                      IconButton(
                        onPressed: () => Sound.playUrl(v.audioUrl),
                        icon: const Icon(Icons.volume_up_rounded,
                            color: kTeal, size: 30),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (!flipped)
          BigButton(
            text: 'Show the answer',
            icon: Icons.flip_rounded,
            onPressed: () => setState(() => flipped = true),
          )
        else
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: kOrange,
                      padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: () => _answer(false),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Not yet'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: kGreen,
                      padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: () => _answer(true),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Got it'),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 単語テスト(vocabulary タブの単語から自動で作る4択)
//   問題の形: 単語 → 意味 / 意味 → 単語 / 音声 → 単語(音声があるとき)
// -----------------------------------------------------------------------------
class _WordTestStep extends StatefulWidget {
  final Map step;
  const _WordTestStep(this.step);
  @override
  State<_WordTestStep> createState() => _WordTestStepState();
}

class _WordTestStepState extends State<_WordTestStep> {
  List<Map<String, dynamic>> qs = [];
  int index = 0;
  int? selected;
  bool checked = false;
  int correct = 0;
  bool made = false;

  void _make(List<VocabItem> words, List<VocabItem> pool) {
    final r = List.of(words)..shuffle();
    qs = [];
    for (var i = 0; i < r.length; i++) {
      final v = r[i];
      // 問題の形を順番に変える
      final kinds = ['word', 'meaning', if (v.audioUrl.isNotEmpty) 'audio'];
      final kind = kinds[i % kinds.length];
      final showWord = kind == 'meaning'; // 選択肢が単語か
      String label(VocabItem x) => showWord || kind == 'audio'
          ? x.word
          : x.meaning;
      final others = pool
          .where((x) => x.id != v.id && label(x) != label(v) && label(x).isNotEmpty)
          .toList()
        ..shuffle();
      final seen = <String>{label(v)};
      final choices = <String>[label(v)];
      for (final o in others) {
        if (choices.length >= 4) break;
        if (seen.add(label(o))) choices.add(label(o));
      }
      choices.shuffle();
      qs.add({
        'kind': kind,
        'item': v,
        'choices': choices,
        'answer': choices.indexOf(label(v)),
      });
    }
    index = 0;
    correct = 0;
    selected = null;
    checked = false;
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final words = data.vocabOfLesson('${widget.step['lessonId']}')
        .where((v) => v.word.isNotEmpty && v.meaning.isNotEmpty)
        .toList();
    if (words.length < 2) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        _StepHeader(widget.step),
        const EmptyMessage(Icons.quiz_outlined, 'Not enough words for a test yet'),
      ]);
    }
    if (!made) {
      // 選択肢には、ほかの課の単語も使う(この課の単語が少ないとき)
      final pool = [
        ...words,
        ...data.vocab.where((v) =>
            v.lessonId != '${widget.step['lessonId']}' &&
            v.word.isNotEmpty &&
            v.meaning.isNotEmpty),
      ];
      _make(words, pool);
      made = true;
    }

    if (index >= qs.length) {
      final best = data.stepProgress('${widget.step['id']}')?['score'];
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 30),
          Icon(Icons.emoji_events_rounded,
              size: 72,
              color: correct == qs.length ? kFlame : Colors.grey.shade500),
          const SizedBox(height: 12),
          Text('You got $correct / ${qs.length}',
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          if (best != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Last saved score: $best',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade700)),
            ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () => setState(() => made = false),
            icon: const Icon(Icons.replay),
            label: const Text('Try again (new order)'),
          ),
          _doneButton(context, widget.step,
              text: 'Save my score', score: correct, total: qs.length),
        ],
      );
    }

    final q = qs[index];
    final v = q['item'] as VocabItem;
    final kind = q['kind'] as String;
    final choices = (q['choices'] as List).cast<String>();
    final answer = q['answer'] as int;

    Widget prompt;
    String ask;
    if (kind == 'audio') {
      ask = 'Listen. Which word is it?';
      prompt = Center(
        child: IconButton.filled(
          iconSize: 44,
          style: IconButton.styleFrom(backgroundColor: kTeal),
          onPressed: () => Sound.playUrl(v.audioUrl),
          icon: const Icon(Icons.volume_up_rounded),
        ),
      );
    } else if (kind == 'meaning') {
      ask = 'Which Japanese word means this?';
      prompt = Text(v.meaning,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800));
    } else {
      ask = 'What does this mean?';
      prompt = Column(children: [
        Text(v.word,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
        if (checked && v.reading.isNotEmpty)
          Text(v.reading, style: TextStyle(color: Colors.grey.shade700)),
      ]);
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (index == 0) _StepHeader(widget.step),
        const SizedBox(height: 8),
        Text('Question ${index + 1} / ${qs.length}',
            style: TextStyle(
                color: Colors.grey.shade600, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(ask, style: const TextStyle(fontSize: 16)),
        const SizedBox(height: 16),
        prompt,
        const SizedBox(height: 18),
        for (var i = 0; i < choices.length; i++)
          Card(
            color: !checked
                ? (selected == i ? kPrimary.withValues(alpha: 0.12) : null)
                : (i == answer
                    ? kGreen.withValues(alpha: 0.18)
                    : (selected == i ? kRed.withValues(alpha: 0.15) : null)),
            child: ListTile(
              title: Text(choices[i], style: const TextStyle(fontSize: 18)),
              trailing: checked && i == answer
                  ? const Icon(Icons.check_circle, color: kGreen)
                  : (checked && selected == i
                      ? const Icon(Icons.cancel, color: kRed)
                      : null),
              onTap: checked ? null : () => setState(() => selected = i),
            ),
          ),
        if (checked)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                '${v.word}${v.reading.isNotEmpty ? '（${v.reading}）' : ''} = ${v.meaning}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        const SizedBox(height: 16),
        if (!checked)
          BigButton(
            text: 'Check',
            icon: Icons.fact_check_outlined,
            onPressed: () {
              if (selected == null) {
                showMessage(context, 'Choose an answer first');
                return;
              }
              setState(() {
                checked = true;
                if (selected == answer) correct++;
              });
            },
          )
        else
          BigButton(
            text: index + 1 < qs.length ? 'Next question' : 'See my score',
            icon: Icons.arrow_forward_rounded,
            onPressed: () => setState(() {
              index++;
              selected = null;
              checked = false;
            }),
          ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 2. オンデマンド視聴
// -----------------------------------------------------------------------------
class _VideoStep extends StatelessWidget {
  final Map step;
  const _VideoStep(this.step);

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final l = data.lesson('${step['lessonId']}');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _StepHeader(step),
        const SizedBox(height: 8),
        if (l == null)
          const EmptyMessage(Icons.videocam_off, 'Lesson not found')
        else ...[
          Text(l.title,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          BigButton(
            text: 'Watch video',
            icon: Icons.play_arrow_rounded,
            onPressed: () => openLink(context, l.videoUrl),
          ),
          if (l.materials.isNotEmpty) ...[
            const SizedBox(height: 16),
            const SectionTitle('Lesson materials'),
            for (final m in l.materials)
              Card(
                child: ListTile(
                  leading: const IconBox(Icons.description_outlined,
                      color: kTeal),
                  title: Text(m['title'] ?? 'Material'),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => openLink(context, m['url'] ?? ''),
                ),
              ),
          ],
        ],
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: BigButton(
            text: 'I watched the video',
            icon: Icons.check_rounded,
            color: kGreen,
            onPressed: () async {
              if (l != null) await data.setLessonProgress(l, 1);
              await data.completeStep('${step['id']}');
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 3. 文法チェック(選択問題)
// -----------------------------------------------------------------------------
class _GrammarStep extends StatefulWidget {
  final Map step;
  const _GrammarStep(this.step);
  @override
  State<_GrammarStep> createState() => _GrammarStepState();
}

class _GrammarStepState extends State<_GrammarStep> {
  int index = 0;
  int? selected;
  bool checked = false;
  int correct = 0;

  @override
  Widget build(BuildContext context) {
    final qs =
        context.watch<AppData>().grammarFor('${widget.step['lessonId']}');
    if (qs.isEmpty) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        _StepHeader(widget.step),
        const EmptyMessage(Icons.rule, 'No questions yet'),
      ]);
    }

    // 全問おわり
    if (index >= qs.length) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 30),
          Icon(Icons.emoji_events_rounded,
              size: 72,
              color: correct == qs.length ? kFlame : Colors.grey.shade500),
          const SizedBox(height: 12),
          Text('You got $correct / ${qs.length}',
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () => setState(() {
              index = 0;
              correct = 0;
              selected = null;
              checked = false;
            }),
            icon: const Icon(Icons.replay),
            label: const Text('Try again'),
          ),
          _doneButton(context, widget.step,
              text: 'Save my score', score: correct, total: qs.length),
        ],
      );
    }

    final q = qs[index];
    final answer = int.tryParse('${q['answer']}') ?? 0;
    final choices = <int, String>{};
    for (var i = 1; i <= 4; i++) {
      final c = '${q['choice$i'] ?? ''}'.trim();
      if (c.isNotEmpty) choices[i] = c;
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (index == 0) _StepHeader(widget.step),
        const SizedBox(height: 8),
        Text('Question ${index + 1} / ${qs.length}',
            style: TextStyle(
                color: Colors.grey.shade600, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text('${q['question']}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 14),
        for (final e in choices.entries)
          Card(
            color: !checked
                ? (selected == e.key ? kPrimary.withValues(alpha: 0.12) : null)
                : (e.key == answer
                    ? kGreen.withValues(alpha: 0.18)
                    : (selected == e.key
                        ? kRed.withValues(alpha: 0.15)
                        : null)),
            child: ListTile(
              leading: CircleAvatar(
                radius: 14,
                backgroundColor: kPrimary.withValues(alpha: 0.12),
                child: Text('${e.key}',
                    style: const TextStyle(fontSize: 12, color: kPrimary)),
              ),
              title: Text(e.value, style: const TextStyle(fontSize: 18)),
              trailing: checked && e.key == answer
                  ? const Icon(Icons.check_circle, color: kGreen)
                  : (checked && selected == e.key
                      ? const Icon(Icons.cancel, color: kRed)
                      : null),
              onTap: checked ? null : () => setState(() => selected = e.key),
            ),
          ),
        if (checked && '${q['explanation'] ?? ''}'.isNotEmpty) ...[
          const SizedBox(height: 8),
          Card(
            color: Colors.amber.shade50,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text('${q['explanation']}',
                  style: const TextStyle(height: 1.5)),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (!checked)
          BigButton(
            text: 'Check',
            icon: Icons.fact_check_outlined,
            onPressed: () {
              if (selected == null) {
                showMessage(context, 'Choose an answer first');
                return;
              }
              setState(() {
                checked = true;
                if (selected == answer) correct++;
              });
            },
          )
        else
          BigButton(
            text: index + 1 < qs.length ? 'Next question' : 'See my score',
            icon: Icons.arrow_forward_rounded,
            onPressed: () => setState(() {
              index++;
              selected = null;
              checked = false;
            }),
          ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// 4. 会話を聞く
// -----------------------------------------------------------------------------
class _DialogStep extends StatefulWidget {
  final Map step;
  const _DialogStep(this.step);
  @override
  State<_DialogStep> createState() => _DialogStepState();
}

class _DialogStepState extends State<_DialogStep> {
  bool showText = false;
  int playing = -1;
  bool playingAll = false;

  Future<void> _playLine(List<Map> lines, int i) async {
    setState(() => playing = i);
    await Sound.playUrl('${lines[i]['audioUrl'] ?? ''}');
    if (mounted) setState(() => playing = -1);
  }

  Future<void> _playAll(List<Map> lines) async {
    setState(() => playingAll = true);
    for (var i = 0; i < lines.length; i++) {
      if (!mounted || !playingAll) break;
      if ('${lines[i]['audioUrl'] ?? ''}'.isEmpty) continue;
      await _playLine(lines, i);
    }
    if (mounted) setState(() => playingAll = false);
  }

  @override
  void dispose() {
    playingAll = false;
    Sound.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lines =
        context.watch<AppData>().dialogFor('${widget.step['lessonId']}');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _StepHeader(widget.step),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: lines.isEmpty
                    ? null
                    : (playingAll
                        ? () {
                            setState(() => playingAll = false);
                            Sound.stop();
                          }
                        : () => _playAll(lines)),
                icon: Icon(playingAll ? Icons.stop : Icons.play_arrow),
                label: Text(playingAll ? 'Stop' : 'Play all'),
              ),
            ),
            const SizedBox(width: 10),
            FilterChip(
              label: const Text('Show text'),
              selected: showText,
              onSelected: (v) => setState(() => showText = v),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (lines.isEmpty)
          const EmptyMessage(Icons.forum_outlined, 'No conversation yet'),
        for (var i = 0; i < lines.length; i++)
          _LineBubble(
            line: lines[i],
            showText: showText,
            highlight: playing == i,
            trailing: '${lines[i]['audioUrl'] ?? ''}'.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.volume_up_rounded),
                    onPressed: () => _playLine(lines, i),
                  ),
          ),
        _doneButton(context, widget.step),
      ],
    );
  }
}

/// 会話の吹き出し(A は左、B は右)
class _LineBubble extends StatelessWidget {
  final Map line;
  final bool showText;
  final bool highlight;
  final Widget? trailing;
  final String? overrideText;
  const _LineBubble(
      {required this.line,
      required this.showText,
      this.highlight = false,
      this.trailing,
      this.overrideText});

  @override
  Widget build(BuildContext context) {
    final isA = '${line['speaker']}'.toUpperCase() != 'B';
    final color = isA ? kTeal : kSecondary;
    final text = overrideText ??
        (showText ? '${line['text'] ?? ''}' : '・・・');
    final translation = '${line['translation'] ?? ''}';
    final bubble = Flexible(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: highlight ? 0.25 : 0.1),
          borderRadius: BorderRadius.circular(16),
          border: highlight ? Border.all(color: color, width: 2) : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, style: const TextStyle(fontSize: 18, height: 1.4)),
            if (showText && translation.isNotEmpty && overrideText == null)
              Text(translation,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
          ],
        ),
      ),
    );
    final avatar = CircleAvatar(
      radius: 16,
      backgroundColor: color,
      child: Text(isA ? 'A' : 'B',
          style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.w800)),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment:
            isA ? MainAxisAlignment.start : MainAxisAlignment.end,
        children: isA
            ? [avatar, const SizedBox(width: 8), bubble, if (trailing != null) trailing!]
            : [if (trailing != null) trailing!, bubble, const SizedBox(width: 8), avatar],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 5. 会話練習(A = 音声が流れる、B = 学生が録音して答える)
// -----------------------------------------------------------------------------
class _RoleplayStep extends StatefulWidget {
  final Map step;
  const _RoleplayStep(this.step);
  @override
  State<_RoleplayStep> createState() => _RoleplayStepState();
}

class _RoleplayStepState extends State<_RoleplayStep> {
  final _recorder = AudioRecorder();
  int current = 0; // 今のセリフの番号
  bool busy = false; // A の音声が流れている
  bool recording = false;
  final hints = <int>{}; // ヒント(B のセリフ)を見た行
  final recordings = <int, String>{}; // 行番号 → 録音(blob: URL / パス)
  final recordedBytes = <int, Uint8List>{};
  bool saved = false;

  @override
  void dispose() {
    _recorder.dispose();
    Sound.stop();
    super.dispose();
  }

  bool _isA(Map line) => '${line['speaker']}'.toUpperCase() != 'B';

  Future<void> _playA(List<Map> lines) async {
    setState(() => busy = true);
    await Sound.playUrl('${lines[current]['audioUrl'] ?? ''}');
    if (!mounted) return;
    setState(() {
      busy = false;
      current++;
    });
  }

  Future<void> _startB() async {
    if (!await _recorder.hasPermission()) {
      if (mounted) showMessage(context, 'Microphone permission is needed');
      return;
    }
    await Sound.stop();
    await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc),
        path: 'roleplay_$current.m4a');
    setState(() => recording = true);
  }

  Future<void> _stopB() async {
    final path = await _recorder.stop();
    if (path != null) {
      recordings[current] = path;
      try {
        recordedBytes[current] = await XFile(path).readAsBytes();
      } catch (e) {
        debugPrint('read recording error: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      recording = false;
      current++;
    });
  }

  Future<void> _playConversation(List<Map> lines) async {
    setState(() => busy = true);
    for (var i = 0; i < lines.length; i++) {
      if (!mounted) return;
      if (_isA(lines[i])) {
        await Sound.playUrl('${lines[i]['audioUrl'] ?? ''}');
      } else if (recordings[i] != null) {
        await Sound.playRecording(recordings[i]!);
      }
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _save(String lessonTitle) async {
    final data = context.read<AppData>();
    final id = data.studentId.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
    var n = 0;
    for (final e in recordedBytes.entries) {
      n++;
      final ext = (recordings[e.key] ?? '').endsWith('.m4a') && !kIsWeb
          ? 'm4a'
          : 'webm';
      await data.addSubmission(
        assignmentId: '',
        title: 'Role-play: $lessonTitle (B line $n)',
        fileName:
            '${id.isEmpty ? '' : '${id}_'}roleplay_${widget.step['lessonId']}_$n.$ext',
        bytes: e.value,
        note: 'Role-play practice',
      );
    }
    await data.completeStep('${widget.step['id']}');
    if (mounted) {
      setState(() => saved = true);
      showMessage(context, 'Saved to your Portfolio');
    }
  }

  void _restart() {
    Sound.stop();
    setState(() {
      current = 0;
      hints.clear();
      recordings.clear();
      recordedBytes.clear();
      saved = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final lessonId = '${widget.step['lessonId']}';
    final lines = data.dialogFor(lessonId);
    final lessonTitle = data.lesson(lessonId)?.title ?? lessonId;
    if (lines.isEmpty) {
      return ListView(padding: const EdgeInsets.all(16), children: [
        _StepHeader(widget.step),
        const EmptyMessage(Icons.forum_outlined, 'No conversation yet'),
      ]);
    }
    final finished = current >= lines.length;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _StepHeader(widget.step),
        const SizedBox(height: 8),
        // ここまでのセリフ
        for (var i = 0; i < lines.length && i <= current; i++)
          if (i < current || finished)
            _LineBubble(
              line: lines[i],
              showText: true,
              overrideText: _isA(lines[i])
                  ? null
                  : (recordings[i] != null ? '🎙 My answer' : '(skipped)'),
              trailing: !_isA(lines[i]) && recordings[i] != null
                  ? IconButton(
                      icon: const Icon(Icons.play_arrow_rounded),
                      onPressed: () => Sound.playRecording(recordings[i]!),
                    )
                  : null,
            ),

        const SizedBox(height: 12),
        if (!finished) ...[
          // 今のセリフ
          if (_isA(lines[current])) ...[
            _LineBubble(
                line: lines[current],
                showText: true,
                highlight: true),
            const SizedBox(height: 12),
            BigButton(
              text: busy ? 'A is speaking…' : '▶  Play A',
              icon: Icons.volume_up_rounded,
              color: kTeal,
              onPressed: busy ? () {} : () => _playA(lines),
            ),
          ] else ...[
            Card(
              color: kSecondary.withValues(alpha: 0.08),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    const Text('Your turn! You are B.',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    if (hints.contains(current))
                      Text('${lines[current]['text']}',
                          style: const TextStyle(fontSize: 18))
                    else
                      TextButton.icon(
                        onPressed: () => setState(() => hints.add(current)),
                        icon: const Icon(Icons.lightbulb_outline),
                        label: const Text('Show hint'),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            BigButton(
              text: recording ? '■  Stop' : '●  B: Answer',
              icon: recording ? Icons.stop_rounded : Icons.mic_rounded,
              color: recording ? kRed : kSecondary,
              onPressed: recording ? _stopB : _startB,
            ),
            TextButton(
              onPressed: recording ? null : () => setState(() => current++),
              child: const Text('Skip this line'),
            ),
          ],
        ] else ...[
          // 全部おわり
          const Text('Great job! Listen to your conversation.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          BigButton(
            text: busy ? 'Playing…' : 'Listen to our conversation',
            icon: Icons.headphones_rounded,
            color: kTeal,
            onPressed: busy ? () {} : () => _playConversation(lines),
          ),
          const SizedBox(height: 10),
          if (!saved)
            BigButton(
              text: 'Save to my Portfolio',
              icon: Icons.save_alt_rounded,
              color: kGreen,
              onPressed: () => _save(lessonTitle),
            )
          else
            BigButton(
              text: 'Back to the lesson',
              icon: Icons.arrow_back_rounded,
              color: kGreen,
              onPressed: () => Navigator.pop(context),
            ),
          TextButton.icon(
            onPressed: _restart,
            icon: const Icon(Icons.replay),
            label: const Text('Try again'),
          ),
        ],
      ],
    );
  }
}


// =============================================================================
// 受講期間・Start・Completed のカード(授業の画面の一番上)
// =============================================================================
class LessonProgressCard extends StatelessWidget {
  final Lesson lesson;
  const LessonProgressCard(this.lesson, {super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final l = lesson;
    final rec = data.lessonRecord(l.id);
    final started = data.lessonStarted(l.id);
    final completed = data.lessonCompleted(l.id);
    final ready = data.lessonReadyToComplete(l.id);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final notYet = l.publishedAt.isNotEmpty && today.compareTo(l.publishedAt) < 0;
    final overdue =
        l.availableUntil.isNotEmpty && today.compareTo(l.availableUntil) > 0;
    final period = (l.publishedAt.isEmpty && l.availableUntil.isEmpty)
        ? 'Any time'
        : '${l.publishedAt.isEmpty ? '…' : l.publishedAt}  →  ${l.availableUntil.isEmpty ? '…' : l.availableUntil}';
    final sent = rec == null ||
        ((!started || rec['startSent'] == true) &&
            (!completed || rec['completeSent'] == true));

    Widget status;
    if (completed) {
      final onTime = data.lessonOnTime(l);
      status = _statusLine(
          onTime ? Icons.verified_rounded : Icons.warning_amber_rounded,
          onTime ? kGreen : kOrange,
          onTime
              ? 'Completed on ${rec?['completedAt']}  (on time)'
              : 'Completed on ${rec?['completedAt']}  (late)');
    } else if (started) {
      status = _statusLine(Icons.play_circle_fill_rounded, kPrimary,
          'Started on ${rec?['startedAt']}');
    } else {
      status = _statusLine(Icons.radio_button_unchecked, Colors.grey.shade600,
          notYet ? 'This lesson starts on ${l.publishedAt}' : 'Not started yet');
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.date_range_rounded, color: kPrimary),
                  const SizedBox(width: 8),
                  const Text('Study period',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                  const Spacer(),
                  if (overdue && !completed)
                    const Tag('Overdue', color: kRed),
                ],
              ),
              const SizedBox(height: 6),
              Text(period,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              status,
              if (!sent && data.recordUrl.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                      'Not sent to your teacher yet. It will be sent when you are online.',
                      style: TextStyle(
                          fontSize: 12, color: Colors.grey.shade600)),
                ),
              const SizedBox(height: 12),
              if (!started)
                BigButton(
                  text: 'Start',
                  icon: Icons.play_arrow_rounded,
                  onPressed: () {
                    if (notYet) {
                      showMessage(
                          context, 'You can start on ${l.publishedAt}.');
                      return;
                    }
                    if (data.studentId.isEmpty) {
                      showMessage(context,
                          'Please enter your Student ID in Settings first.');
                      return;
                    }
                    data.startLesson(l);
                  },
                )
              else if (!completed) ...[
                BigButton(
                  text: 'Completed',
                  icon: Icons.flag_rounded,
                  color: ready ? kGreen : Colors.grey,
                  onPressed: () async {
                    if (!ready) {
                      showMessage(context,
                          'Finish all the steps and homework first.');
                      return;
                    }
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Finish this lesson?'),
                        content: const Text(
                            'Your teacher will see that you completed this lesson.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Cancel')),
                          FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Completed')),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    await data.completeLesson(l);
                    if (!context.mounted) return;
                    final goMap = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Lesson complete! 🎉'),
                        content: Text(data.lessonOnTime(l)
                            ? 'Great job. You finished this lesson on time. Your teacher can see it.'
                            : 'You finished this lesson. Your teacher can see it.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Close')),
                          FilledButton.icon(
                            onPressed: () => Navigator.pop(ctx, true),
                            icon: const Icon(Icons.map_rounded),
                            label: const Text('My learning map'),
                          ),
                        ],
                      ),
                    );
                    if (goMap == true && context.mounted) {
                      Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const LearningMapScreen()));
                    }
                  },
                ),
                if (!ready)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                        'The button turns green when all steps are done.',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade600)),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusLine(IconData icon, Color color, String text) => Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: TextStyle(color: color, fontWeight: FontWeight.w700))),
        ],
      );
}

// =============================================================================
// 作文の例文(先生がドライブに置いた写真)
// =============================================================================

/// ドライブのリンク → 画像として表示できる URL
String imageUrl(String url) {
  final u = url.trim();
  final m = RegExp(r'drive\.google\.com/(?:file/d/|open\?id=|uc\?(?:export=\w+&)?id=)([\w-]+)')
      .firstMatch(u);
  if (m != null) return 'https://drive.google.com/thumbnail?id=${m[1]}&sz=w1600';
  return u;
}

class ExampleImages extends StatelessWidget {
  final String urls; // ; 区切り
  const ExampleImages(this.urls, {super.key});

  @override
  Widget build(BuildContext context) {
    final list = urls
        .split(';')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (list.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        leading: const Icon(Icons.photo_library_outlined, color: kTeal),
        title: const Text('Example essay (from your teacher)',
            style: TextStyle(fontWeight: FontWeight.w700)),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: [
          for (final u in list) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.network(
                imageUrl(u),
                fit: BoxFit.contain,
                webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                errorBuilder: (_, __, ___) => Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('Could not show the picture here.',
                      style: TextStyle(color: Colors.grey.shade600)),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => openLink(context, u),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Open full size'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}


// =============================================================================
// Lesson path - 1課でやることを、最初から最後まで1本の道順で見せる
//   ▶ Start → 1〜7 のステップ → Class board → 🏁 Completed
//   Start の前でも全部の項目と説明が見える(鍵マーク付き)
// =============================================================================
enum _PathState { done, next, todo, locked }

class LessonPathCard extends StatelessWidget {
  final Lesson lesson;
  const LessonPathCard(this.lesson, {super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final l = lesson;
    final steps = data.stepsFor(l.id);
    final started = data.lessonStarted(l.id);
    final completed = data.lessonCompleted(l.id);
    final ready = data.lessonReadyToComplete(l.id);
    final boardReq = l.boardMode != 'free';
    final boardOk = data.boardDone(l.id);
    final rec = data.lessonRecord(l.id);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final notYet =
        l.publishedAt.isNotEmpty && today.compareTo(l.publishedAt) < 0;
    final overdue =
        l.availableUntil.isNotEmpty && today.compareTo(l.availableUntil) > 0;
    final period = (l.publishedAt.isEmpty && l.availableUntil.isEmpty)
        ? 'Any time'
        : '${l.publishedAt.isEmpty ? '…' : l.publishedAt}  →  ${l.availableUntil.isEmpty ? '…' : l.availableUntil}';
    final sent = rec == null ||
        ((!started || rec['startSent'] == true) &&
            (!completed || rec['completeSent'] == true));

    // 次にやる項目
    String next = '';
    if (!started) {
      next = 'start';
    } else {
      final i = steps.indexWhere((s) => !data.isStepDone(s));
      if (i >= 0) {
        next = '${steps[i]['id']}';
      } else if (boardReq && !boardOk) {
        next = 'board';
      } else if (!completed) {
        next = 'finish';
      }
    }
    final total = steps.length + 2 + (boardReq ? 1 : 0);
    final done = (started ? 1 : 0) +
        steps.where(data.isStepDone).length +
        (boardReq && boardOk ? 1 : 0) +
        (completed ? 1 : 0);

    _PathState stateOf(String key, bool isDone) {
      if (isDone) return _PathState.done;
      if (key == next) return _PathState.next;
      return started ? _PathState.todo : _PathState.locked;
    }

    final rows = <Widget>[];

    // ▶ Start
    rows.add(_PathRow(
      badge: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
      state: started ? _PathState.done : _PathState.next,
      title: 'Start',
      subtitle: started
          ? 'Started on ${rec?['startedAt'] ?? ''}'
          : notYet
              ? 'You can start on ${l.publishedAt}.'
              : 'Tap Start to begin. Your teacher will see the date.',
      first: true,
      action: started
          ? null
          : FilledButton.icon(
              onPressed: () => pressStartLesson(context, l),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Start'),
            ),
    ));

    // 1〜7 のステップ
    for (var i = 0; i < steps.length; i++) {
      final st = steps[i];
      final type = '${st['type']}';
      final isDone = data.isStepDone(st);
      final prog = data.stepProgress('${st['id']}');
      final instr = '${st['instructions'] ?? ''}'.trim();
      rows.add(_PathRow(
        number: i + 1,
        state: stateOf('${st['id']}', isDone),
        title: '${st['title']}',
        kindIcon: stepIcon(type),
        kindLabel: stepTypeLabel(type),
        subtitle: instr,
        extra: prog?['score'] != null
            ? 'Score: ${prog!['score']} / ${prog['total'] ?? '?'}'
            : null,
        onTap: () => openStep(context, st),
      ));
    }

    // Class board
    final prompt = l.boardPrompt.isNotEmpty
        ? l.boardPrompt
        : (boardReq
            ? boardDefaultPrompt(l.boardMode)
            : 'Optional: ask questions, comment, or share a recording.');
    rows.add(_PathRow(
      number: boardReq ? steps.length + 1 : null,
      badge: boardReq
          ? null
          : Icon(boardModeIcon(l.boardMode), color: Colors.white, size: 18),
      state: boardReq
          ? stateOf('board', boardOk)
          : (boardOk ? _PathState.done : _PathState.todo),
      title: 'Class board',
      kindIcon: boardModeIcon(l.boardMode),
      kindLabel: boardReq ? 'With your class' : 'Optional',
      subtitle: prompt,
      onTap: () {
        if (!started) {
          showMessage(context, 'Press "Start" at the top of the lesson first.');
          return;
        }
        Navigator.push(
            context, MaterialPageRoute(builder: (_) => BoardScreen(l)));
      },
    ));

    // 🏁 Completed
    String finishText;
    if (completed) {
      finishText = data.lessonOnTime(l)
          ? 'Completed on ${rec?['completedAt']}  (on time)'
          : 'Completed on ${rec?['completedAt']}  (late)';
    } else if (ready && started) {
      finishText = 'All done! Tap Completed to tell your teacher.';
    } else {
      finishText = 'Finish everything above, then tap Completed.';
    }
    rows.add(_PathRow(
      badge: const Icon(Icons.flag_rounded, color: Colors.white, size: 18),
      state: completed
          ? _PathState.done
          : (next == 'finish' ? _PathState.next : (started ? _PathState.todo : _PathState.locked)),
      title: 'Completed',
      subtitle: finishText,
      last: true,
      action: (started && !completed)
          ? FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: ready ? kGreen : Colors.grey),
              onPressed: () => pressCompleteLesson(context, l),
              icon: const Icon(Icons.flag_rounded),
              label: const Text('Completed'),
            )
          : null,
    ));

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.route_rounded, color: kPrimary),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Lesson path',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                  Text('$done / $total',
                      style: TextStyle(
                          color: Colors.grey.shade700,
                          fontWeight: FontWeight.w700)),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: total == 0 ? 0 : done / total,
                  minHeight: 8,
                  color: kGreen,
                  backgroundColor: Colors.grey.shade200,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(Icons.date_range_rounded,
                      size: 18, color: Colors.grey.shade700),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('Study period: $period',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (overdue && !completed) const Tag('Overdue', color: kRed),
                ],
              ),
              if (!sent && data.recordUrl.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                      'Not sent to your teacher yet. It will be sent when you are online.',
                      style: TextStyle(
                          fontSize: 12, color: Colors.grey.shade600)),
                ),
              const SizedBox(height: 12),
              ...rows,
            ],
          ),
        ),
      ),
    );
  }
}

class _PathRow extends StatelessWidget {
  final int? number;
  final Widget? badge;
  final _PathState state;
  final String title;
  final String subtitle;
  final IconData? kindIcon;
  final String? kindLabel;
  final String? extra;
  final Widget? action;
  final VoidCallback? onTap;
  final bool first;
  final bool last;
  const _PathRow({
    this.number,
    this.badge,
    required this.state,
    required this.title,
    this.subtitle = '',
    this.kindIcon,
    this.kindLabel,
    this.extra,
    this.action,
    this.onTap,
    this.first = false,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final isNext = state == _PathState.next;
    final color = switch (state) {
      _PathState.done => kGreen,
      _PathState.next => kPrimary,
      _ => Colors.grey.shade400,
    };
    Widget circle = CircleAvatar(
      radius: 17,
      backgroundColor: color,
      child: state == _PathState.done
          ? const Icon(Icons.check, color: Colors.white, size: 20)
          : state == _PathState.locked && number != null
              ? const Icon(Icons.lock_outline, color: Colors.white, size: 16)
              : (badge ??
                  Text('${number ?? ''}',
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w800))),
    );
    final line = Colors.grey.shade300;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 40,
              child: Column(
                children: [
                  Container(
                      width: 3, height: 8, color: first ? Colors.transparent : line),
                  circle,
                  Expanded(
                      child: Container(
                          width: 3,
                          color: last ? Colors.transparent : line)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Container(
                margin: const EdgeInsets.only(top: 4, bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isNext ? kPrimary.withValues(alpha: 0.07) : null,
                  borderRadius: BorderRadius.circular(12),
                  border: isNext
                      ? Border.all(color: kPrimary.withValues(alpha: 0.4))
                      : null,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(title,
                              style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: state == _PathState.locked
                                      ? Colors.grey.shade700
                                      : null)),
                        ),
                        if (isNext) const Tag('Next', color: kPrimary),
                        if (onTap != null && !isNext)
                          Icon(Icons.chevron_right, color: Colors.grey.shade500),
                      ],
                    ),
                    if (kindLabel != null) ...[
                      const SizedBox(height: 2),
                      Row(children: [
                        if (kindIcon != null)
                          Icon(kindIcon, size: 14, color: Colors.grey.shade600),
                        const SizedBox(width: 4),
                        Text(kindLabel!,
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey.shade600)),
                        if (extra != null) ...[
                          const SizedBox(width: 8),
                          Text(extra!,
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: kGreen,
                                  fontWeight: FontWeight.w700)),
                        ],
                      ]),
                    ],
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(subtitle,
                          style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: Colors.grey.shade800)),
                    ],
                    if (action != null) ...[
                      const SizedBox(height: 8),
                      action!,
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Start を押したとき
void pressStartLesson(BuildContext context, Lesson l) {
  final data = context.read<AppData>();
  final today = DateTime.now().toIso8601String().substring(0, 10);
  if (l.publishedAt.isNotEmpty && today.compareTo(l.publishedAt) < 0) {
    showMessage(context, 'You can start on ${l.publishedAt}.');
    return;
  }
  if (data.studentId.isEmpty) {
    showMessage(context, 'Please log in first.');
    return;
  }
  data.startLesson(l);
}

/// Completed を押したとき
Future<void> pressCompleteLesson(BuildContext context, Lesson l) async {
  final data = context.read<AppData>();
  if (!data.lessonReadyToComplete(l.id)) {
    showMessage(context,
        data.boardRequired(l.id) && !data.boardDone(l.id)
            ? 'Finish all the steps and write on the Class board first.'
            : 'Finish all the steps and homework first.');
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Finish this lesson?'),
      content: const Text(
          'Your teacher will see that you completed this lesson.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Completed')),
      ],
    ),
  );
  if (ok != true) return;
  await data.completeLesson(l);
  if (!context.mounted) return;
  final goMap = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Lesson complete! 🎉'),
      content: Text(data.lessonOnTime(l)
          ? 'Great job. You finished this lesson on time. Your teacher can see it.'
          : 'You finished this lesson. Your teacher can see it.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Close')),
        FilledButton.icon(
          onPressed: () => Navigator.pop(ctx, true),
          icon: const Icon(Icons.map_rounded),
          label: const Text('My learning map'),
        ),
      ],
    ),
  );
  if (goMap == true && context.mounted) {
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => const LearningMapScreen()));
  }
}
