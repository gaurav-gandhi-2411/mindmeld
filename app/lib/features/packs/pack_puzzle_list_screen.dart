import 'package:flutter/material.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/packs.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:mindmeld/features/win/win_screen.dart';
import 'package:mindmeld/iap/entitlements.dart';

/// Pack date key used both for [PuzzleScreen.date] and for constructing the
/// contract's synthetic pack payload date ("{packId}-{NNN}").
String packDateKey(String packId, int idx) =>
    '$packId-${idx.toString().padLeft(3, '0')}';

/// Themed-pack puzzle list (phase 6c) — shows puzzles 1..count for one pack
/// with won/attempted/unplayed status, themed with the pack's accent color.
///
/// Tapping a puzzle pushes [PuzzleScreen] in pack mode wrapped in a [Theme]
/// seeded from the pack's accent so the whole puzzle screen carries the
/// pack's visual identity.
class PackPuzzleListScreen extends StatefulWidget {
  const PackPuzzleListScreen({
    super.key,
    required this.pack,
    required this.lang,
    this.iapGateway,
    this.payloadClient,
  });

  final Pack pack;
  final String lang;

  /// Optional [IapGateway] override (used in tests); currently unused
  /// directly by this screen but threaded through so a future re-lock check
  /// (e.g. subscription expiry) has a single injection point.
  final IapGateway? iapGateway;

  /// Test override for the puzzle screen's client.
  final PayloadClient? payloadClient;

  @override
  State<PackPuzzleListScreen> createState() => _PackPuzzleListScreenState();
}

class _PackPuzzleListScreenState extends State<PackPuzzleListScreen> {
  List<PackPuzzleState> _states = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final states = await AppPersistence.instance
        .loadPackStatesForPack(widget.pack.id, widget.lang);
    if (mounted) {
      setState(() {
        _states = states;
        _loading = false;
      });
    }
  }

  Map<int, PackPuzzleState> get _byIdx => {for (final s in _states) s.idx: s};

  Future<void> _play(int idx) async {
    DailyPayload? played;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (routeContext) => Theme(
          data: buildPackTheme(
              Theme.of(context), widget.pack.accent, widget.pack.accentDark),
          child: PuzzleScreen(
            lang: widget.lang,
            date: packDateKey(widget.pack.id, idx),
            packId: widget.pack.id,
            packIdx: idx,
            packTitle: widget.pack.titleFor(widget.lang),
            payloadClient: widget.payloadClient,
            onPayloadLoaded: (payload) => played = payload,
            onWin: () => _finish(routeContext, idx, played!, won: true),
            onLoss: () => _finish(routeContext, idx, played!, won: false),
          ),
        ),
      ),
    );
    _load();
  }

  /// Reads the just-saved [PackPuzzleState] and replaces the puzzle route with the result screen
  /// for [payload], the puzzle already loaded (a second download could fail offline) — mirrors main.dart's daily win/loss flow but
  /// scoped to this screen's own Navigator stack (see spec-phase6c.md).
  Future<void> _finish(BuildContext routeContext, int idx, DailyPayload payload,
      {required bool won}) async {
    final secret = PayloadCodec.decodeSecret(payload);
    final state = await AppPersistence.instance
        .loadPackState(widget.pack.id, idx, widget.lang);
    if (!routeContext.mounted) return;

    final date = packDateKey(widget.pack.id, idx);
    final packName = widget.pack.titleFor(widget.lang);

    Navigator.of(routeContext).pushReplacement(
      MaterialPageRoute<void>(
        builder: (screenCtx) => won
            ? WinScreen(
                secret: secret,
                guesses: state?.guesses ?? const [],
                lang: widget.lang,
                date: date,
                onPlayAgain: () => Navigator.of(screenCtx).pop(),
                parGuesses: payload.parGuesses,
                maxGuesses: payload.maxGuesses,
                hintsUsed: state?.hintsUsed ?? 0,
                packName: packName,
                packPuzzleNumber: idx,
              )
            : LossScreen(
                secret: secret,
                guesses: state?.guesses ?? const [],
                lang: widget.lang,
                date: date,
                onClose: () => Navigator.of(screenCtx).pop(),
                parGuesses: payload.parGuesses,
                maxGuesses: payload.maxGuesses,
                hintsUsed: state?.hintsUsed ?? 0,
                gaveUp: state?.gaveUp ?? false,
                packName: packName,
                packPuzzleNumber: idx,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pack = widget.pack;
    final tokens = Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(WarmerRadius.xs),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [pack.accent, pack.accentDark],
                ),
              ),
            ),
            const SizedBox(width: WarmerSpacing.sm),
            Text(pack.titleFor(widget.lang)),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : pack.count == 0
              ? const Center(child: Text('No puzzles in this pack yet.'))
              : ListView.builder(
                  itemCount: pack.count,
                  itemBuilder: (ctx, i) {
                    final idx = i + 1;
                    final state = _byIdx[idx];
                    final won = state?.won ?? false;
                    final lost = state != null && state.gaveUp && !won;
                    final inProgress =
                        state != null && !state.isFinished && !won && !lost;
                    // Pinned to the light-mode accentInk token (not the
                    // current `tokens`) — this ink sits on a pack's own
                    // accent colour, which is theme-independent, so the ink
                    // must stay fixed across light/dark app theme too.
                    final wonIconInk = pack.accent.computeLuminance() < 0.25
                        ? Colors.white
                        : WarmerTokens.light.accentInk;

                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor: won
                            ? pack.accent
                            : lost
                                ? colorScheme.surfaceContainerHighest
                                : pack.accent.withValues(alpha: 0.14),
                        child: Icon(
                          won
                              ? Icons.check
                              : lost
                                  ? Icons.close
                                  : Icons.play_arrow,
                          color: won
                              ? wonIconInk
                              : lost
                                  ? tokens.text3
                                  : pack.accentDark,
                        ),
                      ),
                      title: Text('Puzzle #$idx'),
                      subtitle: Text(
                        won
                            ? 'Solved'
                            : lost
                                ? 'Attempted'
                                : inProgress
                                    ? 'In progress'
                                    : 'Not played',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _play(idx),
                    );
                  },
                ),
    );
  }
}
