/// Calendar arithmetic for streaks. Every day is counted from year, month and day in UTC, so a
/// daylight-saving change (a local day of 23 or 25 hours) cannot lose or add one.
library;

DateTime _utc(DateTime day) => DateTime.utc(day.year, day.month, day.day);

/// Calendar days from [from] to [to], whatever their times of day; negative when [to] is earlier.
int calendarDays(DateTime from, DateTime to) =>
    _utc(to).difference(_utc(from)).inDays;

/// The days ("yyyy-MM-dd") strictly between [from] and [to], oldest first.
Iterable<String> daysBetween(DateTime from, DateTime to) sync* {
  final start = _utc(from);
  for (var i = 1; i < calendarDays(from, to); i++) {
    yield start.add(Duration(days: i)).toIso8601String().substring(0, 10);
  }
}

/// The days strictly between the last win and [day] that the player missed: all but those in
/// [noPuzzle], which had no puzzle to play.
int missedDays(
  DateTime lastWin,
  DateTime day, [
  Set<String> noPuzzle = const {},
]) => daysBetween(lastWin, day).where((d) => !noPuzzle.contains(d)).length;
