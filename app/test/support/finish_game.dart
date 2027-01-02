/// Finishing a daily puzzle, as the app does it.
library;

import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unposted_results.dart';

extension FinishGame on SocialService {
  /// What the board does (queues the result) and then the result screen (sends what waits).
  Future<void> finishGame({
    required String date,
    required String outcome,
    required int guessesUsed,
    required int par,
    required int scoreVsPar,
    required String lang,
  }) async {
    await keepResult(UnpostedResult(
      date: date,
      outcome: outcome,
      guessesUsed: guessesUsed,
      par: par,
      scoreVsPar: scoreVsPar,
      lang: lang,
    ));
    await sendWaiting();
  }
}
