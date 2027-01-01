import 'package:flutter/material.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/features/branding/heat_rings_mark.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kOnboardingDone = 'onboarding_done';

/// Returns whether the user has completed onboarding.
Future<bool> hasSeenOnboarding() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(_kOnboardingDone) ?? false;
}

/// Mark onboarding as complete.
Future<void> markOnboardingDone() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(_kOnboardingDone, true);
}

/// 4-page onboarding flow shown on first launch.
///
/// Pages:
///   1. What is Warmer?
///   2. How guessing works (semantic similarity)
///   3. Temperature bands explained
///   4. Hints and streaks
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _controller = PageController();
  int _page = 0;

  static const _pages = [
    _OnboardingPage(
      leading: HeatRingsMark(size: 88),
      title: 'Welcome to Warmer',
      body: 'Every day there is a secret word. Your goal is to guess it using '
          'semantic similarity — the AI ranks how close each guess is.',
    ),
    _OnboardingPage(
      icon: Icons.bar_chart,
      title: 'Guessing works by meaning',
      body: 'Enter any word from the vocabulary. You\'ll see its rank '
          '(#1 = secret word) and a similarity score. '
          'Words that mean similar things rank closer!',
    ),
    _OnboardingPage(
      icon: Icons.thermostat,
      title: 'Temperature bands',
      body: '🟥 Scorching — very close\n'
          '🟧 Hot — nearby\n'
          '🟨 Warm — in the neighbourhood\n'
          '🟦 Cold — far away\n'
          '⬜ Freezing — very far\n\n'
          'Work your way up to Scorching!',
    ),
    _OnboardingPage(
      icon: Icons.lightbulb_outline,
      title: 'Hints & Streaks',
      body: 'Stuck? Use a hint — it reveals a word at a known rank. '
          'Each hint uses one of your guesses.\n\n'
          'Play every day to build your streak. '
          'Playing past midnight? Finish before you leave, and it still counts for that '
          'puzzle\'s day.\n\n'
          'Good luck! 🧠',
    ),
  ];

  void _next() {
    if (_page < _pages.length - 1) {
      _controller.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } else {
      _finish();
    }
  }

  Future<void> _finish() async {
    await markOnboardingDone();
    widget.onDone();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _controller,
                itemCount: _pages.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (_, i) => _pages[i],
              ),
            ),
            // Page dots
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(
                _pages.length,
                (i) => AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(
                      horizontal: WarmerSpacing.xs, vertical: WarmerSpacing.md),
                  width: i == _page ? 20 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: i == _page
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  WarmerSpacing.xl, 0, WarmerSpacing.xl, WarmerSpacing.xl),
              child: Row(
                children: [
                  if (_page > 0)
                    TextButton(
                      onPressed: () => _controller.previousPage(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeInOut,
                      ),
                      child: const Text('Back'),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: _finish,
                    child: const Text('Skip'),
                  ),
                  const SizedBox(width: WarmerSpacing.sm),
                  FilledButton(
                    onPressed: _next,
                    child: Text(
                      _page == _pages.length - 1 ? 'Start playing!' : 'Next',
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

class _OnboardingPage extends StatelessWidget {
  const _OnboardingPage({
    this.icon,
    this.leading,
    required this.title,
    required this.body,
  }) : assert(
          icon != null || leading != null,
          'Provide either icon or leading.',
        );

  /// Material icon shown when [leading] is null.
  final IconData? icon;

  /// Custom leading widget (e.g. the brand mark) shown instead of [icon].
  final Widget? leading;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(WarmerSpacing.xxl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          leading ??
              Icon(icon, size: 80, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: WarmerSpacing.xxl),
          Text(
            title,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: WarmerSpacing.lg),
          Text(
            body,
            style: Theme.of(context).textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
