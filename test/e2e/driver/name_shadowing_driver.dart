// Driver of test/e2e/name_shadowing_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `name_shadowing.yaml`, then
// runs it in its own isolate.
import 'dart:isolate';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final results = <String, Object?>{};

  results['client'] = Function_().runtimeType.toString();
  results['model'] = Function_2.fromJson({'id': 'x'}).id;

  final counts = Counts.fromJson({
    r'$int': 1,
    r'$bool': true,
    r'$double': 1.5,
    r'$num': 2,
  });
  final copy = counts.copyWith(int2: 3, bool2: false, double2: 2.5, num2: 4.0);
  results['int'] = copy.toJson()[r'$int'];
  results['bool'] = copy.toJson()[r'$bool'];

  results['red'] = A.fromJson({'b.c': 'red'}).bC?.toJson();
  results['blue'] = AB.fromJson({'c': 'blue'}).c?.toJson();

  port.send(results);
}
