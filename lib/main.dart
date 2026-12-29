import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'household_page.dart';
import 'sign_in_page.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _key = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY',
  defaultValue: String.fromEnvironment('SUPABASE_ANON_KEY'),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_url.isEmpty || _key.isEmpty) {
    runApp(const RaicesApp(configured: false));
    return;
  }

  await Supabase.initialize(url: _url, publishableKey: _key);
  runApp(const ProviderScope(child: RaicesApp()));
}

class RaicesApp extends StatefulWidget {
  const RaicesApp({super.key, this.configured = true});

  final bool configured;

  @override
  State<RaicesApp> createState() => _RaicesAppState();
}

class _RaicesAppState extends State<RaicesApp> {
  late final _router = GoRouter(
    routes: [GoRoute(path: '/', builder: (_, _) => const _SessionPage())],
  );

  @override
  void dispose() {
    if (widget.configured) _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF2D5A43),
        surface: const Color(0xFFF6F7F2),
      ),
      useMaterial3: true,
    );
    if (!widget.configured) {
      return MaterialApp(
        title: 'Raíces',
        debugShowCheckedModeBanner: false,
        theme: light,
        home: const Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Configura la URL y la clave pública de Supabase para abrir Raíces.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }
    return MaterialApp.router(
      title: 'Raíces',
      debugShowCheckedModeBanner: false,
      routerConfig: _router,
      theme: light,
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2D5A43),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
    );
  }
}

final _clientProvider = Provider((ref) => Supabase.instance.client);
final _authProvider = StreamProvider((ref) {
  return ref.watch(_clientProvider).auth.onAuthStateChange;
});

class _SessionPage extends ConsumerWidget {
  const _SessionPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(_clientProvider);
    final state = ref.watch(_authProvider);
    final session = client.auth.currentSession;
    if (session != null) {
      return HouseholdPage(
        key: ValueKey(session.user.id),
        client: client,
        userId: session.user.id,
      );
    }
    if (state.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return SignInPage(client: client);
  }
}
