import 'retro_sound.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'household_page.dart';
import 'features/memberships/new_password_page.dart';
import 'sign_in_page.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _key = String.fromEnvironment(
  'SUPABASE_PUBLISHABLE_KEY',
  defaultValue: String.fromEnvironment('SUPABASE_ANON_KEY'),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const localTesting = bool.fromEnvironment('RAICES_LOCAL');
  if (_url.isEmpty ||
      _key.isEmpty ||
      _key.startsWith('PON_AQUI_') ||
      (!localTesting && _url != 'https://wxmgnnivvuujfhwdpveh.supabase.co')) {
    runApp(const RaicesApp(configured: false));
    return;
  }

  final preferences = await SharedPreferences.getInstance();
  if (!preferences.containsKey('auth.direct')) {
    await preferences.remove(pendingEmailKey);
    await preferences.setBool('auth.direct', true);
  }
  retro.initialize(preferences);
  await Supabase.initialize(url: _url, publishableKey: _key);
  runApp(
    ProviderScope(
      overrides: [preferencesProvider.overrideWithValue(preferences)],
      child: const RaicesApp(),
    ),
  );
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
    final fields = InputDecorationTheme(
      filled: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
    );
    final buttons = FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(84, 50),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
      ),
    );
    final light = ThemeData(
      inputDecorationTheme: fields,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF2D5A43),
        primary: const Color(0xFF2D5A43),
        primaryContainer: const Color(0xffDCECE1),
        surface: const Color(0xFFFFFFFF),
      ),
      scaffoldBackgroundColor: const Color(0xffF6F7F2),
      appBarTheme: const AppBarTheme(backgroundColor: Color(0xffF6F7F2)),
      filledButtonTheme: buttons,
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
    return ListenableBuilder(
      listenable: retro,
      builder: (_, _) => MaterialApp.router(
        themeMode: retro.theme,
        title: 'Raíces',
        debugShowCheckedModeBanner: false,
        routerConfig: _router,
        theme: light,
        darkTheme: ThemeData(
          inputDecorationTheme: fields,
          filledButtonTheme: buttons,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF2D5A43),
            brightness: Brightness.dark,
            surface: const Color(0xff1D2520),
          ),
          scaffoldBackgroundColor: const Color(0xff141A16),
          useMaterial3: true,
        ),
      ),
    );
  }
}

final preferencesProvider = Provider<SharedPreferences>(
  (ref) => throw StateError('Faltan las preferencias de la sesión.'),
);
final clientProvider = Provider((ref) => Supabase.instance.client);
final _authProvider = StreamProvider((ref) {
  return ref.watch(clientProvider).auth.onAuthStateChange;
});

class _SessionPage extends ConsumerWidget {
  const _SessionPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(clientProvider);
    final state = ref.watch(_authProvider);
    final session = client.auth.currentSession;
    final preferences = ref.watch(preferencesProvider);
    final pending = preferences.getString(pendingEmailKey);
    if (session != null) {
      if (needsPassword(
        session.user.email,
        pending,
        state.asData?.value.event,
      )) {
        return NewPasswordPage(
          client: client,
          onSaved: () async {
            await preferences.remove(pendingEmailKey);
            if (context.mounted) ref.invalidate(_authProvider);
          },
        );
      }
      return HouseholdPage(
        key: ValueKey(session.user.id),
        client: client,
        userId: session.user.id,
      );
    }
    return SignInPage(client: client, linkError: state.error);
  }
}
