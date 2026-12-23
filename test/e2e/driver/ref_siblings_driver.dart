// Driver of test/e2e/ref_siblings_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `issue_38.json`, then runs
// it in its own isolate.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final empty = Holder.fromJson({'owner': null});
  final full = Holder.fromJson({
    'owner': {'id': 1},
    'backup': null,
    'members': [null],
    'byRole': {'admin': null},
  });
  port.send({
    'owner': empty.owner?.toJson(),
    'default backup': empty.backup?.toJson(),
    'null backup': full.backup?.toJson(),
    'members': full.toJson()['members'],
    'byRole': full.toJson()['byRole'],
  });
}
