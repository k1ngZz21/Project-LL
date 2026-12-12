import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../core/localization/app_language.dart';
import '../../core/privacy_notice.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/section_header.dart';
import 'privacy_policy_screen.dart';

/// The notice's text, for the first-sign-in gate and for Settings.
class PrivacyNoticeText extends StatelessWidget {
  const PrivacyNoticeText({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (heading, body) in privacyNoticeSections) ...[
          TrText(heading, style: theme.titleSmall),
          const SizedBox(height: 4),
          TrText(
            body,
            style: theme.bodyMedium?.copyWith(
              color: AppColors.inkSoft,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }
}

/// Shows [child] once [uid] has accepted the current notice. Until then the
/// notice is shown with an accept button and a way to sign out.
class PrivacyNoticeGate extends StatefulWidget {
  const PrivacyNoticeGate({
    required this.uid,
    required this.store,
    required this.child,
    this.email,
    this.onSignOut,
    super.key,
  });

  final String uid;

  /// The account's email, so an account just created on this phone can
  /// claim the acknowledgment given on the sign-up form.
  final String? email;
  final PrivacyNoticeStore store;
  final Widget child;
  final Future<void> Function()? onSignOut;

  @override
  State<PrivacyNoticeGate> createState() => _PrivacyNoticeGateState();
}

class _PrivacyNoticeGateState extends State<PrivacyNoticeGate> {
  late Future<DateTime?> _accepted = widget.store.acceptedAt(
    widget.uid,
    email: widget.email,
  );
  bool _saving = false;
  String? _error;

  @override
  void didUpdateWidget(PrivacyNoticeGate old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) {
      _accepted = widget.store.acceptedAt(widget.uid, email: widget.email);
    }
  }

  Future<void> _accept() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.accept(widget.uid);
      if (mounted) setState(() => _accepted = Future.value(DateTime.now()));
    } on Object {
      if (mounted) {
        setState(() => _error = 'Your answer could not be saved. Try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<DateTime?>(
    future: _accepted,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      if (snapshot.data != null) return widget.child;
      return Scaffold(
        body: SafeArea(
          child: ListView(
            key: const ValueKey('privacy-notice-gate'),
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SectionHeader(
                        title: 'Privacy and security',
                        subtitle: 'Please read how LearnLite handles your information before you start.',
                      ),
                      const SizedBox(height: 16),
                      const LearnLiteCard(
                        padding: EdgeInsets.all(AppSpace.lg),
                        child: PrivacyNoticeText(),
                      ),
                      const SizedBox(height: 4),
                      const PrivacyPolicyLink(),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        TrText(
                          _error!,
                          style: const TextStyle(color: AppColors.danger),
                        ),
                      ],
                      const SizedBox(height: 16),
                      LearnLiteButton(
                        key: const ValueKey('privacy-notice-accept'),
                        label: context.tr('I have read this notice'),
                        icon: Icons.check_rounded,
                        isLoading: _saving,
                        onPressed: _saving ? null : _accept,
                      ),
                      if (widget.onSignOut != null) ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _saving ? null : widget.onSignOut,
                          child: const TrText('Sign out'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// The notice, read-only, from Settings.
class PrivacyNoticeScreen extends StatelessWidget {
  const PrivacyNoticeScreen({
    this.uid,
    this.store = const PrivacyNoticeStore(),
    super.key,
  });

  final String? uid;
  final PrivacyNoticeStore store;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
    children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const LearnLiteCard(
                padding: EdgeInsets.all(AppSpace.lg),
                child: PrivacyNoticeText(),
              ),
              const SizedBox(height: 4),
              const PrivacyPolicyLink(),
              if (uid != null)
                FutureBuilder<DateTime?>(
                  future: store.acceptedAt(uid!),
                  builder: (context, snapshot) {
                    final at = snapshot.data;
                    if (at == null) return const SizedBox.shrink();
                    final local = at.toLocal();
                    final date =
                        '${local.year}-${local.month.toString().padLeft(2, '0')}-'
                        '${local.day.toString().padLeft(2, '0')}';
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        '${context.tr('You accepted this notice on')} $date.',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: AppColors.inkSoft),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    ],
  );
}
