import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/normalize.dart';

/// The payload hints that would still help this player, in file order (farthest first), so the
/// first one is the next to reveal and the rest can follow it.
///
/// A hint helps when it is strictly closer than the best guess and than every hint already shown.
/// The answer, and a word already guessed or shown, never count. A file that repeats an entry
/// counts it once.
List<({int rank, String word})> usefulHints({
  required List<({int rank, String word})> hints,
  required List<Guess> guesses,
  required List<RevealedHint> revealed,
  required String answer,
  required String lang,
}) {
  String norm(String word) =>
      lang == 'hi-en' ? normalizeHiEn(word) : word.trim().toLowerCase();

  final seen = {
    norm(answer),
    for (final g in guesses) norm(g.word),
    for (final h in revealed) norm(h.word),
  };
  // Lower rank is closer; null until there is something to beat.
  int? closest;
  for (final rank in [
    for (final g in guesses) g.rank,
    for (final h in revealed) h.rank,
  ]) {
    if (closest == null || rank < closest) closest = rank;
  }

  final useful = <({int rank, String word})>[];
  for (final hint in hints) {
    if (hint.rank <= 1 || (closest != null && hint.rank >= closest)) continue;
    // Once a hint at this rank is shown, another at the same rank is no closer.
    if (useful.isNotEmpty && hint.rank >= useful.last.rank) continue;
    if (!seen.add(norm(hint.word))) continue;
    useful.add(hint);
  }
  return useful;
}
