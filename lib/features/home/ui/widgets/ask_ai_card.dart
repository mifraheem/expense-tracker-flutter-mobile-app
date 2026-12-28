import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../../../core/haptics.dart';
import '../../../../core/icons.dart';
import '../../../../core/motion.dart';
import '../../../../core/theme.dart';
import '../../../../core/widgets/neon_frame.dart';
import '../../../shared/island/island.dart';
import '../../data/ai_ask.dart';

/// The top of Home: ask the assistant about your money. The answer shows
/// under the field; only the latest question is kept.
class AskAiCard extends ConsumerStatefulWidget {
  const AskAiCard({super.key});

  @override
  ConsumerState<AskAiCard> createState() => _AskAiCardState();
}

class _AskAiCardState extends ConsumerState<AskAiCard> {
  final _controller = TextEditingController();
  String? _question;
  String? _answer;
  bool _busy = false;
  bool _failed = false;

  static const _suggestions = ['Food this month', 'Who owes me', 'Fuel budget'];

  @override
  void dispose() {
    _speech.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _ask(String q) async {
    final question = q.trim();
    if (question.isEmpty || _busy) return;
    AppHaptics.light();
    FocusScope.of(context).unfocus();
    _controller.clear();
    setState(() {
      _question = question;
      _answer = null;
      _failed = false;
      _busy = true;
    });
    String answer;
    var failed = false;
    try {
      answer = await askXpense(
        ProviderScope.containerOf(context, listen: false),
        question,
      );
    } on AskException catch (e) {
      answer = e.message;
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _answer = answer;
      _failed = failed;
      _busy = false;
    });
  }

  final _speech = SpeechToText();
  bool _listening = false;

  /// Tap to talk: the words appear in the field as they are recognised;
  /// tap again (or pause) to stop, then send as usual.
  Future<void> _voice() async {
    AppHaptics.light();
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final island = ref.read(islandProvider.notifier);
    final ok = await _speech.initialize(
      onStatus: (s) {
        if (!mounted) return;
        if (s == 'done' || s == 'notListening') {
          setState(() => _listening = false);
        }
      },
      onError: (_) {
        if (mounted) setState(() => _listening = false);
      },
    );
    if (!ok) {
      island.showWarning(
          AppIcons.mic, 'Voice input needs microphone access');
      return;
    }
    setState(() => _listening = true);
    await _speech.listen(
      onResult: (r) {
        _controller.value = TextEditingValue(
          text: r.recognizedWords,
          selection:
              TextSelection.collapsed(offset: r.recognizedWords.length),
        );
      },
      listenOptions: SpeechListenOptions(partialResults: true),
      pauseFor: const Duration(seconds: 3),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return NeonFrame(
      // Toned down: the accent at half strength, fading to nothing.
      colors: [
        p.primary.withValues(alpha: 0.55),
        p.info.withValues(alpha: 0.35),
        p.card,
        p.card,
        p.primary.withValues(alpha: 0.55),
      ],
      fill: p.card,
      radius: AppRadii.hero,
      stroke: 1,
      glow: 6,
      period: const Duration(seconds: 9),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(AppIcons.ai, size: AppIconSize.md, color: p.accentText),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  'Ask Xpense',
                  style: AppTextStyles.rowTitle.copyWith(color: p.label),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: TextField(
                      controller: _controller,
                      minLines: 1,
                      maxLines: 5,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      style: AppTextStyles.body.copyWith(color: p.label),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: 'Ask anything about your money',
                        hintStyle: AppTextStyles.body.copyWith(
                          color: p.labelTertiary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                // One button that is the mic until you type, then becomes
                // send, the way a messenger's composer does.
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _controller,
                  builder: (context, v, _) => _MicSendButton(
                    hasText: v.text.trim().isNotEmpty,
                    listening: _listening,
                    onMic: _voice,
                    onSend: () => _ask(_controller.text),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final s in _suggestions)
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.xs),
                      child: ActionChip(
                        label: Text(s),
                        labelStyle: AppTextStyles.caption.copyWith(
                          color: p.labelSecondary,
                        ),
                        backgroundColor: p.fill,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _ask(s),
                      ),
                    ),
                ],
              ),
            ),
            AnimatedSize(
              duration: AppMotion.height,
              curve: AppMotion.heightCurve,
              alignment: Alignment.topCenter,
              child: _question == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.md),
                      child: _Answer(
                        question: _question!,
                        answer: _answer,
                        failed: _failed,
                        onClose: () => setState(() {
                          _question = null;
                          _answer = null;
                        }),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mic with a mint ring while the field is empty; a filled mint arrow once
/// there is text. The glyph swaps with a quick scale and turn.
class _MicSendButton extends StatelessWidget {
  const _MicSendButton({
    required this.hasText,
    required this.listening,
    required this.onMic,
    required this.onSend,
  });

  final bool hasText;

  /// While listening the mic is filled; tapping it stops.
  final bool listening;
  final VoidCallback onMic, onSend;

  static const double _size = AppSpacing.tapTarget - AppSpacing.sm;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final duration = AppMotion.resolve(context, AppMotion.med);
    final send = hasText && !listening;
    final filled = send || listening;
    return Semantics(
      button: true,
      label: send ? 'Ask' : listening ? 'Stop listening' : 'Speak',
      excludeSemantics: true,
      child: Tooltip(
        message: send ? 'Ask' : listening ? 'Stop listening' : 'Speak',
        child: InkResponse(
          onTap: send ? onSend : onMic,
          radius: AppSpacing.tapTarget / 2,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.enter,
            width: _size,
            height: _size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: filled ? p.primary : p.primary.withValues(alpha: 0.12),
              border: Border.all(
                color: p.primary.withValues(alpha: filled ? 0 : 0.45),
              ),
            ),
            child: AnimatedSwitcher(
              duration: duration,
              switchInCurve: AppMotion.enter,
              switchOutCurve: AppMotion.exit,
              transitionBuilder: (child, a) => RotationTransition(
                turns: Tween(begin: -0.25, end: 0.0).animate(a),
                child: ScaleTransition(scale: a, child: child),
              ),
              child: Icon(
                send ? AppIcons.send : AppIcons.mic,
                key: ValueKey(send),
                size: AppIconSize.md,
                color: filled ? p.onPrimary : p.accentText,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The latest question and its answer, or a quiet "thinking" line while it
/// is on its way. Selectable so an answer can be copied.
class _Answer extends StatelessWidget {
  const _Answer({
    required this.question,
    required this.answer,
    required this.failed,
    required this.onClose,
  });

  final String question;
  final String? answer;
  final bool failed;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.md, AppSpacing.sm, AppSpacing.xs, AppSpacing.md),
      decoration: BoxDecoration(
        color: p.fill,
        borderRadius: BorderRadius.circular(AppRadii.inner),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  question,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption.copyWith(
                    color: p.labelSecondary,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close answer',
                visualDensity: VisualDensity.compact,
                icon: Icon(AppIcons.close,
                    size: AppIconSize.sm, color: p.labelSecondary),
                onPressed: onClose,
              ),
            ],
          ),
          if (answer == null)
            Semantics(
              liveRegion: true,
              child: Text(
                'Thinking…',
                style: AppTextStyles.rowDetail.copyWith(
                  color: p.labelSecondary,
                ),
              ),
            )
          else
            Semantics(
              liveRegion: true,
              child: SelectableText(
                answer!,
                style: AppTextStyles.body.copyWith(
                  color: failed ? p.negative : p.label,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
