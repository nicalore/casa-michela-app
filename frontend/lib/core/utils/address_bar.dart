import 'address_bar_stub.dart' if (dart.library.js_interop) 'address_bar_web.dart';

// The browser's address without its query, so a reload does not repeat what it asked.
void dropAddressQuery() => dropAddressQueryImpl();
