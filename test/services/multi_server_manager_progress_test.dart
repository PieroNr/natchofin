import 'package:flutter_test/flutter_test.dart';

void main() {
  // refreshTokensForProfile starts connectivity monitoring after a successful
  // bind, which touches platform channels.
  TestWidgetsFlutterBinding.ensureInitialized();
}
