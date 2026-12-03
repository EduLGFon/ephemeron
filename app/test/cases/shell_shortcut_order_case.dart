import 'package:ephemeron/app/shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('number shortcuts include primary and overflow destinations', () {
    expect(
      shortcutDestinationOrder(
        const <int>[0, 1, 2, 3, 4],
        const <int>[5, 6, 7, 8],
      ),
      const <int>[0, 1, 2, 3, 4, 5, 6, 7, 8],
    );
  });

  test('number shortcuts stay bounded when a group is empty', () {
    expect(
      shortcutDestinationOrder(const <int>[0, 1], const <int>[]),
      const <int>[0, 1],
    );
    expect(shortcutDestinationOrder(const <int>[], const <int>[5]), const <int>[
      5,
    ]);
  });
}
