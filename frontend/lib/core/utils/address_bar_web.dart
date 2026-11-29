import 'package:web/web.dart' as web;

void dropAddressQueryImpl()
{
  web.window.history.replaceState(null, '', web.window.location.pathname);
}
