import 'request_notifications.dart';

/// Les notifications des demandes passent par le site web ; ailleurs, sans objet.
bool requestNotificationsSupported() => false;

Future<bool> requestNotificationsEnabled() async => false;

Future<RequestNotificationsOutcome> enableRequestNotifications() async => RequestNotificationsOutcome.unsupported;

Future<void> disableRequestNotifications() async {}
