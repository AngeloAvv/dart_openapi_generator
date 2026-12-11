// Driver of test/e2e/reserved_names_e2e_test.dart: names that convert to
// the core functions the generated code calls must not shadow them, and
// operations whose ids convert alike keep a schema each. If the generated
// code does not compile, this driver does not start.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  // A property `@identical` keeps its wire name; copyWith and == still work.
  final doc = Doc.fromJson({'@identical': 'x', 'name': 'n'});
  results['identical'] = doc.toJson()['@identical'];
  results['copy'] = doc.copyWith(identical2: 'y').identical2;
  results['equal'] = doc == Doc.fromJson({'@identical': 'x', 'name': 'n'});

  // `$fetch` and `fetch` each keep their inline response schema.
  results['fetch'] = [
    FetchResponse.fromJson({'a': 'x'}).a,
    Fetch2Response.fromJson({'b': 'y'}).b,
  ];
  // `@@@` (falls back to `PostA`) and `postA` each keep their request body.
  results['bodies'] = [
    PostArequest.fromJson({'first': 'x'}).first,
    PostA2Request.fromJson({'second': 'y'}).second,
  ];
  port.send(results);
}
