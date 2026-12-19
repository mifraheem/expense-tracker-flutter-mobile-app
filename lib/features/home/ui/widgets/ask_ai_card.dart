import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/haptics.dart';
import '../../../../core/icons.dart';
import '../../../../core/motion.dart';
import '../../../../core/theme.dart';
import '../../../../core/widgets/neon_frame.dart';
import '../../../shared/island/island.dart';

/// The top of Home: ask the assistant about your money. The chat itself is
/// not built yet, so sending only says so.
class AskAiCard extends ConsumerStatefulWidget {
  const AskAiCard({super.key});

  @override
  ConsumerState<AskAiCard> createState() => _AskAiCardState();
}

class _AskAiCardState extends ConsumerState<AskAiCard> {
  final _controller = TextEditingController();

  static const _suggestions = ['Food this month', 'Who owes me', 'Fuel budget'];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _ask(String q) {
    if (q.trim().isEmpty) return;
    AppHaptics.light();
    FocusScope.of(context).unfocus();
    _controller.clear();
    ref
        .read(islandProvider.notifier)
        .showInfo(AppIcons.ai, 'AI chat is coming soon');
  }

  void _voice() {
    AppHaptics.light();
    ref
        .read(islandProvider.notifier)
        .showInfo(AppIcons.mic, 'Voice input is coming soon');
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
    required this.onMic,
    required this.onSend,
  });

  final bool hasText;
  final VoidCallback onMic, onSend;

  static const double _size = AppSpacing.tapTarget - AppSpacing.sm;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final duration = AppMotion.resolve(context, AppMotion.med);
    return Semantics(
      button: true,
      label: hasText ? 'Ask' : 'Speak',
      excludeSemantics: true,
      child: Tooltip(
        message: hasText ? 'Ask' : 'Speak',
        child: InkResponse(
          onTap: hasText ? onSend : onMic,
          radius: AppSpacing.tapTarget / 2,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.enter,
            width: _size,
            height: _size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: hasText ? p.primary : p.primary.withValues(alpha: 0.12),
              border: Border.all(
                color: p.primary.withValues(alpha: hasText ? 0 : 0.45),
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
                hasText ? AppIcons.send : AppIcons.mic,
                key: ValueKey(hasText),
                size: AppIconSize.md,
                color: hasText ? p.onPrimary : p.accentText,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
