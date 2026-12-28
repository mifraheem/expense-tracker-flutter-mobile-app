import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/haptics.dart';
import '../../../core/icons.dart';
import '../../../core/motion.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/neon_frame.dart';
import '../../shared/island/island.dart';
import '../data/account_providers.dart';
import '../data/account_repo.dart';
import 'code_boxes.dart';
import 'sign_in_sheet.dart' show kResendSeconds;

/// Set for this run only when the build has no Supabase, so the app stays
/// testable before a project is connected. ponytail: remove once Supabase is
/// in every build.
final previewWithoutAccountProvider = StateProvider<bool>((_) => false);

/// The first screen: sign in with Google or a 6-digit email code. The app
/// opens only once a session exists (the root gate in app.dart).
class WelcomePage extends ConsumerStatefulWidget {
  const WelcomePage({super.key});

  @override
  ConsumerState<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends ConsumerState<WelcomePage> {
  final _email = TextEditingController();
  String _code = '';
  bool _codeStep = false;
  bool _busy = false;
  String? _error;
  int _resendIn = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _email.addListener(() => setState(() => _error = null));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    super.dispose();
  }

  AccountRepo? get _repo => ref.read(accountRepoProvider);
  bool get _emailValid => AccountRepo.isValidEmail(_email.text.trim());

  /// Runs a sign-in call with the busy flag and an inline error.
  Future<bool> _run(Future<void> Function(AccountRepo repo) body) async {
    final repo = _repo;
    if (repo == null) {
      ref
          .read(islandProvider.notifier)
          .showInfo(
            AppIcons.cloudOff,
            'Sign-in is not connected in this build yet',
          );
      return false;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await body(repo);
      return true;
    } on AccountException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    } catch (e) {
      debugPrint('[sign-in] unexpected: $e');
      if (mounted) setState(() => _error = 'Something went wrong. Try again.');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _google() async {
    AppHaptics.light();
    await _run((r) => r.signInWithGoogle(alsoDrive: false));
  }

  Future<void> _sendCode() async {
    if (_busy || !_emailValid) return;
    FocusScope.of(context).unfocus();
    // No Supabase in this build: show the code step anyway, as a preview.
    final ok =
        _repo == null || await _run((r) => r.sendEmailCode(_email.text.trim()));
    if (!ok || !mounted) return;
    setState(() {
      _codeStep = true;
      _code = '';
    });
    _countdown();
  }

  Future<void> _verify() async {
    if (_busy || _code.length != kCodeLength) return;
    if (_repo == null) {
      // Preview: any six digits open the app for this run.
      AppHaptics.success();
      ref.read(previewWithoutAccountProvider.notifier).state = true;
      return;
    }
    final ok = await _run((r) => r.verifyEmailCode(_email.text.trim(), _code));
    if (ok) AppHaptics.success();
  }

  void _countdown() {
    _timer?.cancel();
    setState(() => _resendIn = kResendSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _resendIn <= 1) t.cancel();
      if (mounted) setState(() => _resendIn--);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final configured = ref.watch(accountRepoProvider) != null;
    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: box.maxHeight,
                  maxWidth: AppLayout.formMax,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: AppSpacing.xxxl * 2),
                    const _Brand(),
                    const SizedBox(height: AppSpacing.xxxl * 1.5),
                    AnimatedSwitcher(
                      duration: AppMotion.resolve(context, AppMotion.med),
                      switchInCurve: AppMotion.enter,
                      switchOutCurve: AppMotion.exit,
                      child: _codeStep ? _codeForm(p) : _methodForm(p),
                    ),
                    const SizedBox(height: AppSpacing.xxl),
                    if (!configured)
                      TextButton(
                        onPressed: () =>
                            ref
                                    .read(
                                      previewWithoutAccountProvider.notifier,
                                    )
                                    .state =
                                true,
                        child: const Text('Preview without an account'),
                      ),
                    const SizedBox(height: AppSpacing.lg),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _methodForm(AppPalette p) => Column(
    key: const ValueKey('method'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _BigButton(
        label: 'Continue with Google',
        leading: SvgPicture.asset(
          'assets/branding/google_g.svg',
          width: AppIconSize.md,
          height: AppIconSize.md,
        ),
        background: p.label,
        foreground: p.canvas,
        onPressed: _busy ? null : _google,
      ),
      const SizedBox(height: AppSpacing.xl),
      Row(
        children: [
          Expanded(child: Divider(color: p.hairline)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text(
              'or with email',
              style: AppTextStyles.caption.copyWith(color: p.labelSecondary),
            ),
          ),
          Expanded(child: Divider(color: p.hairline)),
        ],
      ),
      const SizedBox(height: AppSpacing.xl),
      _Field(
        controller: _email,
        hint: 'you@example.com',
        onSubmitted: (_) => _sendCode(),
      ),
      if (_error != null) _ErrorText(_error!),
      const SizedBox(height: AppSpacing.md),
      _BigButton(
        label: 'Send me a code',
        background: p.primary,
        foreground: p.onPrimary,
        busy: _busy,
        onPressed: _emailValid && !_busy ? _sendCode : null,
      ),
      const SizedBox(height: AppSpacing.md),
      Text(
        'No password. We email you a 6-digit code.',
        textAlign: TextAlign.center,
        style: AppTextStyles.caption.copyWith(color: p.labelSecondary),
      ),
    ],
  );

  Widget _codeForm(AppPalette p) => Column(
    key: const ValueKey('code'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Check your email',
        textAlign: TextAlign.center,
        style: AppTextStyles.title.copyWith(color: p.label),
      ),
      const SizedBox(height: AppSpacing.xs),
      Text(
        'Enter the 6-digit code we sent to\n${_email.text.trim()}',
        textAlign: TextAlign.center,
        style: AppTextStyles.rowDetail.copyWith(color: p.labelSecondary),
      ),
      const SizedBox(height: AppSpacing.xl),
      CodeBoxes(
        enabled: !_busy,
        hasError: _error != null,
        onChanged: (v) => setState(() {
          _code = v;
          _error = null;
        }),
        onCompleted: (_) => _verify(),
      ),
      if (_error != null) _ErrorText(_error!),
      const SizedBox(height: AppSpacing.xl),
      _BigButton(
        label: 'Verify and continue',
        background: p.primary,
        foreground: p.onPrimary,
        busy: _busy,
        onPressed: _code.length == kCodeLength && !_busy ? _verify : null,
      ),
      const SizedBox(height: AppSpacing.sm),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _codeStep = false;
                    _error = null;
                    _timer?.cancel();
                  }),
            child: const Text('Change email'),
          ),
          TextButton(
            onPressed: _resendIn > 0 || _busy
                ? null
                : () async {
                    if (await _run(
                      (r) => r.sendEmailCode(_email.text.trim()),
                    )) {
                      _countdown();
                    }
                  },
            child: Text(
              _resendIn > 0 ? 'Resend in ${_resendIn}s' : 'Resend code',
            ),
          ),
        ],
      ),
    ],
  );
}

/// The app mark in the same soft neon as the Ask card, then the name and
/// one line on what it does.
class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      children: [
        SizedBox.square(
          dimension: AppSpacing.xxxl * 2.5,
          child: NeonFrame(
            colors: [
              p.primary.withValues(alpha: 0.6),
              p.info.withValues(alpha: 0.4),
              p.card,
              p.primary.withValues(alpha: 0.6),
            ],
            fill: p.card,
            radius: AppRadii.hero,
            stroke: 1,
            glow: 10,
            period: const Duration(seconds: 9),
            child: Center(
              child: Icon(
                AppIcons.wallet,
                size: AppIconSize.empty,
                color: p.accentText,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xxl),
        Text(
          'Xpense',
          style: AppTextStyles.largeTitle.copyWith(color: p.label),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Every rupee, sorted.\nYour bank emails become entries on their own.',
          textAlign: TextAlign.center,
          style: AppTextStyles.body.copyWith(color: p.labelSecondary),
        ),
      ],
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.hint,
    required this.onSubmitted,
  });
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadii.card),
      borderSide: BorderSide(color: p.hairline),
    );
    return TextField(
      controller: controller,
      keyboardType: TextInputType.emailAddress,
      autofillHints: const [AutofillHints.email],
      autocorrect: false,
      textInputAction: TextInputAction.send,
      onSubmitted: onSubmitted,
      style: AppTextStyles.body.copyWith(color: p.label),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: AppTextStyles.body.copyWith(color: p.labelTertiary),
        prefixIcon: Icon(
          AppIcons.mailOutline,
          size: AppIconSize.md,
          color: p.labelSecondary,
        ),
        filled: true,
        fillColor: p.card,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.lg,
        ),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: p.accentText, width: 1.5),
        ),
      ),
    );
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({
    required this.label,
    required this.background,
    required this.foreground,
    required this.onPressed,
    this.leading,
    this.busy = false,
  });
  final String label;
  final Color background, foreground;
  final VoidCallback? onPressed;
  final Widget? leading;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      height: AppSpacing.tapTarget + AppSpacing.sm,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: background,
          foregroundColor: foreground,
          disabledBackgroundColor: p.fill,
          disabledForegroundColor: p.labelTertiary,
          shape: const StadiumBorder(),
          textStyle: AppTextStyles.button,
        ),
        child: busy
            ? SizedBox.square(
                dimension: AppIconSize.md,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: foreground,
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (leading != null) ...[
                    leading!,
                    const SizedBox(width: AppSpacing.md),
                  ],
                  Text(label),
                ],
              ),
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.sm),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: AppTextStyles.rowDetail.copyWith(color: context.palette.negative),
    ),
  );
}
