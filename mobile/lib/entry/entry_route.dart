/// Which interface a web page shows, from its address: `/admin` (with or
/// without a trailing slash) is the admin interface; every other page is the
/// student interface. The server's API lives under `/admin/...` too, but a
/// browser only loads the app at these two exact paths.
bool isAdminPagePath(String path) => path == '/admin' || path == '/admin/';
