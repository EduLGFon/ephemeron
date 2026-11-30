// Picks a writable directory for the on-disk Drift database.
export 'database_directory_io.dart'
    if (dart.library.js_interop) 'database_directory_web.dart';
