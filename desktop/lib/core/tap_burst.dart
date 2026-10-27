/// Counts quick taps: [tap] returns true on the [count]th tap inside [window], then starts over.
class TapBurst {
  TapBurst({this.count = 7, this.window = const Duration(seconds: 3)});
  final int count;
  final Duration window;
  final List<DateTime> _taps = [];

  bool tap([DateTime? now]) {
    final t = now ?? DateTime.now();
    _taps.add(t);
    _taps.removeWhere((x) => t.difference(x) > window);
    if (_taps.length >= count) {
      _taps.clear();
      return true;
    }
    return false;
  }
}
