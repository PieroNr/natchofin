import 'package:flutter_test/flutter_test.dart';
import 'package:natchofin/screens/settings/tracker_service_info.dart';
import 'package:natchofin/services/discord_rpc_service.dart';

void main() {
  test('no tracker is offered while Natchofin-hosted services are off', () {
    expect(TrackerServiceInfo.all, isEmpty);
  });

  test('Discord presence is unavailable while Natchofin-hosted services are off', () {
    expect(DiscordRPCService.isAvailable, isFalse);
  });
}
