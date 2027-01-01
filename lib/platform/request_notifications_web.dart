import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import '../utils/app_logger.dart';
import 'request_notifications.dart';

/// Relais des notifications, sur la même origine que le site (le cookie de
/// session HolyArrs l'accompagne, c'est lui qui prouve le droit d'approuver).
const _relay = '/api/v1/natchofin-notif';
const _worker = '/natchofin-sw.js';

Uri _relayUri(String path) => Uri.base.resolve('$_relay$path');

/// Notifications, service worker et Web Push présents. Sur iPhone, seulement
/// quand le site est ouvert depuis l'écran d'accueil.
bool requestNotificationsSupported() =>
    globalContext.has('Notification') &&
    globalContext.has('PushManager') &&
    (web.window.navigator as JSObject).has('serviceWorker');

Future<web.PushSubscription?> _currentSubscription() async {
  final registration = await web.window.navigator.serviceWorker.getRegistration('/').toDart;
  if (registration == null) return null;
  return registration.pushManager.getSubscription().toDart;
}

Future<bool> requestNotificationsEnabled() async {
  if (!requestNotificationsSupported()) return false;
  try {
    if (web.Notification.permission != 'granted') return false;
    return await _currentSubscription() != null;
  } catch (e) {
    appLogger.d('Request notifications state unavailable', error: e);
    return false;
  }
}

Future<RequestNotificationsOutcome> enableRequestNotifications() async {
  if (!requestNotificationsSupported()) return RequestNotificationsOutcome.unsupported;
  try {
    // En premier : Safari n'accorde l'autorisation que pendant le geste de
    // la personne, avant toute autre attente.
    final permission = (await web.Notification.requestPermission().toDart).toDart;
    if (permission != 'granted') return RequestNotificationsOutcome.denied;

    await web.window.navigator.serviceWorker.register(_worker.toJS, web.RegistrationOptions(scope: '/')).toDart;
    final registration = await web.window.navigator.serviceWorker.ready.toDart;

    final keyResponse = await http.get(_relayUri('/key'));
    if (keyResponse.statusCode != 200) return RequestNotificationsOutcome.failed;
    final key = (jsonDecode(keyResponse.body) as Map<String, dynamic>)['key'] as String;
    final keyBytes = base64Url.decode(base64Url.normalize(key));

    var subscription = await registration.pushManager.getSubscription().toDart;
    subscription ??= await registration.pushManager
        .subscribe(
          web.PushSubscriptionOptionsInit(
            userVisibleOnly: true,
            applicationServerKey: Uint8List.fromList(keyBytes).toJS,
          ),
        )
        .toDart;

    final subscriptionJson = (globalContext['JSON'] as JSObject)
        .callMethod<JSString>('stringify'.toJS, subscription.toJSON())
        .toDart;
    final response = await http.post(
      _relayUri('/subscribe'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'subscription': jsonDecode(subscriptionJson)}),
    );
    if (response.statusCode == 403) {
      await subscription.unsubscribe().toDart;
      return RequestNotificationsOutcome.forbidden;
    }
    if (response.statusCode >= 300) return RequestNotificationsOutcome.failed;
    return RequestNotificationsOutcome.enabled;
  } catch (e, stackTrace) {
    appLogger.w('Could not enable request notifications', error: e, stackTrace: stackTrace);
    return RequestNotificationsOutcome.failed;
  }
}

Future<void> disableRequestNotifications() async {
  if (!requestNotificationsSupported()) return;
  try {
    final subscription = await _currentSubscription();
    if (subscription == null) return;
    final endpoint = subscription.endpoint;
    await subscription.unsubscribe().toDart;
    await http.post(
      _relayUri('/unsubscribe'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'endpoint': endpoint}),
    );
  } catch (e) {
    appLogger.w('Could not disable request notifications', error: e);
  }
}
