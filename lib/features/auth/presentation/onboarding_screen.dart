import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Persists whether the user has completed the initial onboarding walkthrough.
class OnboardingPrefs {
  OnboardingPrefs._();

  static const String _fileName = 'onboarding_state.json';
  static bool? _cachedCompleted;

  /// Returns `true` if onboarding was previously completed.
  static Future<bool> isCompleted() async {
    if (_cachedCompleted != null) return _cachedCompleted!;
    if (kIsWeb) {
      _cachedCompleted = false;
      return false;
    }
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$_fileName');
      if (await file.exists()) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['completed'] == true) {
          _cachedCompleted = true;
          return true;
        }
      }
    } catch (_) {}
    _cachedCompleted = false;
    return false;
  }

  /// Marks onboarding as completed locally.
  static Future<void> markCompleted() async {
    _cachedCompleted = true;
    if (kIsWeb) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$_fileName');
      await file.writeAsString(
        jsonEncode(<String, dynamic>{'completed': true}),
        flush: true,
      );
    } catch (_) {}
  }
}

class _OnboardingSlide {
  final IconData icon;
  final String title;
  final String subtitle;

  const _OnboardingSlide({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
}

/// First-run Material 3 Expressive onboarding walkthrough introducing core features.
class OnboardingScreen extends StatefulWidget {
  /// Invoked when the user finishes or skips onboarding.
  final VoidCallback onCompleted;

  /// Creates an [OnboardingScreen].
  const OnboardingScreen({super.key, required this.onCompleted});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  static const List<_OnboardingSlide> _slides = <_OnboardingSlide>[
    _OnboardingSlide(
      icon: Icons.graphic_eq_rounded,
      title: 'Stream & Discover',
      subtitle:
          'Play millions of tracks with instant search, smart autoplay, and curated mixes.',
    ),
    _OnboardingSlide(
      icon: Icons.tune_rounded,
      title: 'Offline & Audio Controls',
      subtitle:
          'Download songs for offline listening and fine-tune your sound with Equalizer & Crossfade.',
    ),
    _OnboardingSlide(
      icon: Icons.cloud_done_rounded,
      title: 'Synced Everywhere',
      subtitle:
          'Keep your playlists, liked songs, and listening stats backed up across every device.',
    ),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    M3EHaptics.trigger(M3EHapticFeedback.light);
    await OnboardingPrefs.markCompleted();
    widget.onCompleted();
  }

  void _next() {
    M3EHaptics.trigger(M3EHapticFeedback.light);
    if (_currentPage < _slides.length - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    } else {
      _finish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isLast = _currentPage == _slides.length - 1;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
              child: Column(
                children: <Widget>[
                  Align(
                    alignment: Alignment.centerRight,
                    child: AnimatedOpacity(
                      opacity: isLast ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 200),
                      child: TextButton(
                        onPressed: isLast ? null : _finish,
                        child: Text(
                          'Skip',
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: PageView.builder(
                      controller: _pageController,
                      itemCount: _slides.length,
                      onPageChanged: (int idx) {
                        setState(() => _currentPage = idx);
                      },
                      itemBuilder: (BuildContext context, int index) {
                        final _OnboardingSlide slide = _slides[index];
                        return Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Container(
                              width: 112,
                              height: 112,
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(32),
                              ),
                              child: Icon(
                                slide.icon,
                                size: 52,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 36),
                            Text(
                              slide.title,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Text(
                                slide.subtitle,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List<Widget>.generate(_slides.length, (int i) {
                      final bool active = i == _currentPage;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: active ? 28 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: active
                              ? colorScheme.primary
                              : colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    child: M3EButton(
                      style: M3EButtonStyle.filled,
                      shape: M3EButtonShape.round,
                      size: M3EButtonSize.md,
                      onPressed: _next,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Text(
                            isLast ? 'Get Started' : 'Continue',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            isLast
                                ? Icons.check_rounded
                                : Icons.arrow_forward_rounded,
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
