import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../screens/home_shell.dart';
import '../screens/login_screen.dart';
import '../screens/record_collection_screen.dart';
import '../screens/take_order_screen.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final hasSession = Supabase.instance.client.auth.currentSession != null;

  return GoRouter(
    initialLocation: hasSession ? '/beat' : '/login',
    routes: [
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: '/beat',
        builder: (context, state) => const HomeShell(),
      ),
      GoRoute(
        path: '/take-order/:retailerId',
        builder: (context, state) => TakeOrderScreen(
          retailerId: state.pathParameters['retailerId']!,
        ),
      ),
      GoRoute(
        path: '/collect/:retailerId',
        builder: (context, state) => RecordCollectionScreen(
          retailerId: state.pathParameters['retailerId']!,
        ),
      ),
    ],
  );
});
