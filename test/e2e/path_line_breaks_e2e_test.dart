import 'package:test/test.dart';

import '../support/e2e.dart';

void main() {
  test(
    'path literals with line breaks compile and preserve their text',
    () async {
      final message = await runDriver('path_line_breaks_driver.dart', const [
        DriverFixture('path_line_breaks.yaml', 'generated'),
      ]);

      expect(message, ['/a\nb', "/before\r\n/a%2Fb/after\n'\$literal\\end"]);
    },
  );
}
