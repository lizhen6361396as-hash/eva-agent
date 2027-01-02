import 'package:flutter/widgets.dart';

/// MaterialApp's navigator, reachable from native callbacks (the digital human
/// overlay's 「设置」 button) that fire while the app is in the background.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'app-navigator',
);
