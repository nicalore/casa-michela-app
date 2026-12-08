import 'package:flutter/foundation.dart';

import '../../../features/auth/models/me_response.dart';
import '../../../routing/app_router.dart' show canSwitchTo;

// Their phone areas are not complete yet: the web only, for now.
const Set<String> _webOnlyRoles = {'ADMIN', 'PSYCHOLOGIST'};

// Tests walk the shell through those areas' placeholders, with no server.
@visibleForTesting
bool debugOfferWebOnlyRoles = false;

// Whether this app opens the role's area.
bool offeredOnMobile(String role)
{
  return canSwitchTo(role) && (debugOfferWebOnlyRoles || !_webOnlyRoles.contains(role));
}

// The roles this app does not open: the server leaves out what only they receive.
Set<String> hiddenOnMobile()
{
  return debugOfferWebOnlyRoles ? const {} : _webOnlyRoles;
}

// The roles this app offers, in the account's order.
List<String> mobileRolesOf(MeResponse user)
{
  return [for (final String role in user.availableRoles) if (offeredOnMobile(role)) role];
}
