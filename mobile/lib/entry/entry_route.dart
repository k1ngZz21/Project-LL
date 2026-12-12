/// Which interface a web page shows, from its address: `/admin` (with or
/// without a trailing slash) is the admin interface; every other page is the
/// student interface. The server's API lives under `/admin/...` too, but a
/// browser only loads the app at these two exact paths.
bool isAdminPagePath(String path) => path == '/admin' || path == '/admin/';

/// `--dart-define=LEARNLITE_INTERFACE=admin` makes a web build open the admin
/// interface at every address, so `flutter run -d chrome` (which opens `/`)
/// starts straight in the admin on this computer. Any other value, or none,
/// keeps the choice by address.
const forcedInterface = String.fromEnvironment('LEARNLITE_INTERFACE');

/// True when the web page at [path] shows the admin interface.
bool opensAdminInterface(String path, {String forced = forcedInterface}) =>
    forced.trim().toLowerCase() == 'admin' || isAdminPagePath(path);
