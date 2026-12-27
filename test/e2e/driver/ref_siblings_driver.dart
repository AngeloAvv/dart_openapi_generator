// Driver of test/e2e/ref_siblings_e2e_test.dart. Not analyzed in place: the
// test copies it next to the code generated from `issue_38.json`, then runs
// it in its own isolate.
import 'dart:isolate';

import 'package:dio/dio.dart';

import 'generated/generated.dart';

Future<void> main(List<String> args, SendPort port) async {
  final empty = Holder.fromJson({'owner': null});
  final full = Holder.fromJson({
    'owner': {'id': 1},
    'backup': null,
    'members': [null],
    'byRole': {'admin': null},
  });
  final queries = <Map<String, String>>[];
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        queries.add({...options.uri.queryParameters});
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: 200,
            data: {'owner': null},
          ),
        );
      },
    ),
  );
  final api = ApiClient(dio: dio).default_;
  await api.getHolder(by: User(id: 1));
  await api.getHolder(like: User(id: 2));
  await api.getHolder(by: User(), like: User(id: 3));
  String? conflict;
  try {
    await api.getHolder(by: User(id: 1), like: User(id: 2));
  } on ArgumentError catch (e) {
    conflict = e.toString();
  }
  port.send({
    'queries': queries,
    'conflict': conflict,
    'owner': empty.owner?.toJson(),
    'default backup': empty.backup?.toJson(),
    'null backup': full.backup?.toJson(),
    'members': full.toJson()['members'],
    'byRole': full.toJson()['byRole'],
  });
}
