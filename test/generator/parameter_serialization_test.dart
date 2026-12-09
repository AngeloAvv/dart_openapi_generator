import 'package:dart_openapi_generator/src/generator/parameter_serialization.dart';
import 'package:dart_openapi_generator/src/model/schema_object.dart';
import 'package:dart_openapi_generator/src/model/spec_document.dart';
import 'package:test/test.dart';

ParameterObject _param({
  String location = 'query',
  String? style,
  bool? explode,
}) => ParameterObject(
  name: 'p',
  location: location,
  required: false,
  schema: const PrimitiveSchema(primitiveType: 'string'),
  style: style,
  explode: explode,
);

void main() {
  group('ParameterSerialization.resolve', () {
    test('query defaults to an exploded form', () {
      final s = ParameterSerialization.resolve(
        _param(),
        ParameterValueKind.array,
      );
      expect(s.style, ParameterStyle.form);
      expect(s.explode, isTrue);
    });

    test('explode defaults to false for every style but form', () {
      final s = ParameterSerialization.resolve(
        _param(style: 'pipeDelimited'),
        ParameterValueKind.array,
      );
      expect(s.explode, isFalse);
    });

    test('an explicit explode wins', () {
      final s = ParameterSerialization.resolve(
        _param(explode: false),
        ParameterValueKind.object,
      );
      expect(s.style, ParameterStyle.form);
      expect(s.explode, isFalse);
    });

    test('a path accepts matrix and label, and falls back from form', () {
      for (final style in ['matrix', 'label']) {
        final s = ParameterSerialization.resolve(
          _param(location: 'path', style: style, explode: true),
          ParameterValueKind.array,
        );
        expect(s.style.name, style);
        expect(s.explode, isTrue);
      }
      final warnings = <String>[];
      final s = ParameterSerialization.resolve(
        _param(location: 'path', style: 'form'),
        ParameterValueKind.primitive,
        onWarning: warnings.add,
      );
      expect(s.style, ParameterStyle.simple);
      expect(warnings, hasLength(1));
    });

    test('a header only accepts simple', () {
      final warnings = <String>[];
      final s = ParameterSerialization.resolve(
        _param(location: 'header', style: 'matrix'),
        ParameterValueKind.array,
        onWarning: warnings.add,
      );
      expect(s.style, ParameterStyle.simple);
      expect(warnings, hasLength(1));
    });

    test('path and header default to simple', () {
      for (final location in ['path', 'header']) {
        final s = ParameterSerialization.resolve(
          _param(location: location),
          ParameterValueKind.array,
        );
        expect(s.style, ParameterStyle.simple);
        expect(s.explode, isFalse);
      }
    });

    test('a style that cannot express the value warns and falls back', () {
      final warnings = <String>[];
      final s = ParameterSerialization.resolve(
        _param(style: 'deepObject'),
        ParameterValueKind.array,
        onWarning: warnings.add,
      );
      expect(s.style, ParameterStyle.form);
      expect(warnings.single, contains('deepObject'));
    });

    test('a style on a scalar falls back silently', () {
      final warnings = <String>[];
      final s = ParameterSerialization.resolve(
        _param(style: 'pipeDelimited'),
        ParameterValueKind.primitive,
        onWarning: warnings.add,
      );
      expect(s.style, ParameterStyle.form);
      expect(warnings, isEmpty);
    });
    test('a style that does not apply to query warns and uses form', () {
      for (final style in ['simple', 'label', 'matrix']) {
        final warnings = <String>[];
        final s = ParameterSerialization.resolve(
          _param(style: style),
          ParameterValueKind.array,
          onWarning: warnings.add,
        );
        expect(s.style, ParameterStyle.form, reason: style);
        expect(s.explode, isTrue, reason: style);
        expect(warnings.single, contains(style));
      }
    });

    test('a style that does not apply to query ignores its explode', () {
      final s = ParameterSerialization.resolve(
        _param(style: 'simple', explode: false),
        ParameterValueKind.array,
        onWarning: (_) {},
      );
      expect(s.style, ParameterStyle.form);
      expect(s.explode, isTrue);
    });
  });
}
