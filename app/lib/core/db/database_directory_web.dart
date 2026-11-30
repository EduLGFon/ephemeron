// Web uses DriftWebOptions and never resolves a native directory.
Future<Object> resolveDatabaseDirectory() => Future.error(
  UnsupportedError('Database directory resolution is native-only'),
);
