/// What the generated `fromJson` of a `oneOf` with a `discriminator` does with
/// a discriminator value it has no variant for.
enum UnknownDiscriminator {
  /// Throws an `ArgumentError`. The default.
  strict,

  /// Returns the union's generated `Unknown<Name>` variant, which keeps the
  /// raw payload. Lets a client released before the backend added a variant
  /// keep decoding everything else.
  lenient,
}
