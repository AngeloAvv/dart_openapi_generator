import 'package:test/test.dart';

import '../support/e2e.dart';
import '../support/fixtures.dart';

void main() {
  late Map<String, String> files;

  setUpAll(() async {
    files = (await generateFixture('webhooks_callbacks_links.yaml')).files;
  });

  test('webhook and callback models decode and encode', () async {
    expect(
      await runGeneratedDriver(files, 'webhooks_callbacks_links_driver.dart'),
      [
        'Bari',
        'air',
        {'accepted': true},
        2,
        3,
        1.5,
        'kept',
        'a',
        'done',
        'hi',
      ],
    );
  });

  test('webhooks and callbacks have no services', () {
    expect(
      files.keys.where((f) => f.startsWith('services/')),
      unorderedEquals([
        'services/orders_api.dart',
        'services/subscriptions_api.dart',
      ]),
    );
    expect(files.values.join(), isNot(contains('handleShipment')));
  });

  test('a callback shared by operations is generated once', () {
    expect(files.keys.where((f) => f.startsWith('models/shared')), [
      'models/shared_request.dart',
    ]);
  });

  test('links are documented on both methods', () {
    final source = files['services/subscriptions_api.dart']!;
    for (final name in ['subscribe', 'subscribeWithResponse']) {
      final docs = methodSource(source, name)
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.startsWith('///'))
          .map((line) => line.substring(3).trim())
          .join(' ');
      expect(
        docs,
        contains(
          r'Links: - `GetOrder` (`201`): call `OrdersApi.getOrder` with `id` = '
          r'`$response.body#/id`. Reads the order. '
          r'- `Replace` (`201`): call `OrdersApi.putOrdersId` with the body = '
          r'`$response.body`. '
          '- `Shared` (`201`): call '
          '`https://example.com/openapi.yaml#/paths/~1other/get`.',
        ),
      );
    }
    expect(files['services/orders_api.dart'], isNot(contains('Links:')));
  });
}
