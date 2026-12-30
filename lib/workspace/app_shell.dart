import 'package:material_ui/material_ui.dart';

import '../avatar.dart';
import '../family_feed.dart';
import '../personal/personal.dart';
import 'tree.dart';
import 'pixel.dart';
import 'timeline.dart';
import '../retro_sound.dart';
import 'activities.dart';
import 'alarms.dart';
import 'dashboard.dart';
import 'forms.dart';

const icons = <String, IconData>{
  'Inicio': Icons.dashboard_rounded,
  'Historial': Icons.history_rounded,
  'Eventos': Icons.event_available,
  'Personal': Icons.account_balance_wallet_outlined,
  'Menú': Icons.grid_view_rounded,
  'Chat': Icons.chat_bubble_outline,
  'Compras': Icons.shopping_basket_outlined,
  'Alarmas': Icons.notifications_active,
  'Recordatorios': Icons.calendar_month,
  'Árbol Familiar': Icons.park_outlined,
  'Mapa de Aportes': Icons.map_outlined,
  'Reportes': Icons.description_outlined,
  'Mi hogar': Icons.cottage_outlined,
  'Auditoría': Icons.history,
  'Storage': Icons.storage,
  'Perfil y avatar': Icons.face,
  'Sonidos y apariencia': Icons.tune,
  'Cerrar sesión': Icons.logout,
};
List<String> destinations(String role) => role == 'familiar_secundario'
    ? ['Eventos', 'Chat', 'Compras', 'Personal', 'Menú']
    : ['Inicio', 'Historial', 'Eventos', 'Personal', 'Menú'];

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.home,
    required this.management,
    required this.profile,
    required this.unread,
    required this.editProfile,
    required this.notices,
    required this.logout,
  });
  final HomeData home;
  final Widget management;
  final Future<RowData> profile;
  final Future<bool> unread;
  final VoidCallback editProfile, notices, logout;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  HomeData get home => widget.home;
  late String view = destinations(home.role).first;
  bool menu = false;
  void go(String next) {
    retro.play(menu || next == 'Menú' ? 'menu_swoosh' : 'tap_blip');
    setState(() {
      menu = next == 'Menú' && !menu;
      if (next != 'Menú') view = next;
    });
  }

  Future<void> select(String next) async {
    if (next == 'Cerrar sesión') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Cerrar sesión?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Volver'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Cerrar sesión'),
            ),
          ],
        ),
      );
      if (ok == true && mounted) {
        await retro.play('logout_bye');
        widget.logout();
      }
      return;
    }
    if (next == 'Perfil y avatar') {
      widget.editProfile();
      return;
    }
    go(next);
  }

  @override
  Widget build(BuildContext context) => AlarmCenter(
    home: home,
    chat: () => go('Chat'),
    builder: (rows, active) {
      final items = destinations(home.role);
      final body = menu
          ? AnimatedAppMenu(home: home, select: select)
          : switch (view) {
              'Mi hogar' => widget.management,
              'Personal' => Personal(
                client: home.client,
                uid: home.uid,
                family: home,
                back: () => go(items.first),
              ),
              'Árbol Familiar' when home.financial => FamilyTree(
                home: home,
                go: go,
              ),
              'Mapa de Aportes' when home.financial => ContributionMap(home),
              'Historial' => Timeline(home),
              'Eventos' || 'Recordatorios' || 'Compras' => ActivityScreen(
                key: ValueKey(view),
                home: home,
                view: view,
              ),
              'Alarmas' => AlarmHistory(home: home, rows: rows),
              'Chat' => FutureBuilder<List>(
                future: directory,
                builder: (_, s) => FamilyFeed(
                  client: home.client,
                  userId: home.uid,
                  familyId: home.id,
                  names: {
                    for (final p in s.data ?? [])
                      p['user_id']: p['display_name'],
                  },
                  familyNames: {home.id: home.name},
                  embedded: true,
                ),
              ),
              'Sonidos y apariencia' => ListView(
                children: const [SoundPanel()],
              ),
              _ when home.financial => DashboardScreen(
                key: ValueKey(view),
                home: home,
                view: view,
                go: go,
              ),
              _ => widget.management,
            };
      final index = menu
          ? items.length - 1
          : !items.contains(view)
          ? items.length - 1
          : items.indexOf(view);
      final wide = MediaQuery.sizeOf(context).width >= 850;
      return PopScope(
        canPop: !menu,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && menu) go('Menú');
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(menu ? 'Menú' : view),
            actions: [
              IconButton(
                tooltip: 'Avisos',
                onPressed: widget.notices,
                icon: FutureBuilder(
                  future: widget.unread,
                  builder: (_, s) => Badge(
                    isLabelVisible: s.data == true,
                    child: const Icon(Icons.notifications_none),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Alarmas',
                onPressed: () => go('Alarmas'),
                icon: Badge(
                  isLabelVisible: active,
                  child: Icon(
                    active
                        ? Icons.notifications_active
                        : Icons.add_alert_outlined,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Mi perfil',
                onPressed: widget.editProfile,
                icon: FutureBuilder(
                  future: widget.profile,
                  builder: (_, s) =>
                      FamilyAvatar(code: s.data?['avatar'], size: 32),
                ),
              ),
            ],
          ),
          body: Row(
            children: [
              if (wide)
                NavigationRail(
                  labelType: NavigationRailLabelType.all,
                  selectedIndex: index,
                  onDestinationSelected: (i) => go(items[i]),
                  destinations: [
                    for (final i in items)
                      NavigationRailDestination(
                        icon: Icon(icons[i]),
                        label: Text(i),
                      ),
                  ],
                ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 980),
                    child: body,
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: wide
              ? null
              : NavigationBarTheme(
                  data: NavigationBarThemeData(
                    labelTextStyle: WidgetStatePropertyAll(
                      TextStyle(
                        fontSize: MediaQuery.sizeOf(context).width < 360
                            ? 10
                            : 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  child: NavigationBar(
                    selectedIndex: index,
                    onDestinationSelected: (i) => go(items[i]),
                    destinations: [
                      for (final i in items)
                        NavigationDestination(icon: Icon(icons[i]), label: i),
                    ],
                  ),
                ),
        ),
      );
    },
  );
  late final directory = home.client.rpc<List>(
    'household_directory',
    params: {'p_family_id': home.id},
  );
}

class AnimatedAppMenu extends StatelessWidget {
  const AnimatedAppMenu({super.key, required this.home, required this.select});
  final HomeData home;
  final ValueChanged<String> select;
  @override
  Widget build(BuildContext context) {
    final groups = {
      'Familia · ${home.name}': [
        'Eventos',
        'Chat',
        if (!home.financial) 'Historial',
        'Alarmas',
        'Recordatorios',
        'Compras',
      ],
      if (home.financial)
        'Economía y reportes': [
          'Inicio',
          'Historial',
          'Árbol Familiar',
          'Mapa de Aportes',
          if (home.admin) 'Reportes',
        ],
      'Mi hogar y administración': [
        'Mi hogar',
        if (home.admin) ...['Auditoría', 'Storage'],
      ],
      'Ajustes y cuenta': [
        'Perfil y avatar',
        'Sonidos y apariencia',
        'Cerrar sesión',
      ],
    };
    var index = 0;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => select('Personal'),
                icon: const Icon(Icons.person),
                label: const Text('Personal'),
              ),
            ),
            ListenableBuilder(
              listenable: retro,
              builder: (_, child) => IconButton(
                onPressed: () => retro.configure(sound: !retro.enabled),
                tooltip: retro.enabled ? 'Silenciar' : 'Activar sonidos',
                icon: Icon(retro.enabled ? Icons.volume_up : Icons.volume_off),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        for (final group in groups.entries) ...[
          Text(group.key, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final name in group.value)
                TweenAnimationBuilder<double>(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : Duration(milliseconds: 300 + 18 * index++),
                  curve: Interval(
                    .015 * index,
                    .78 + .008 * index,
                    curve: Curves.easeOutCubic,
                  ),
                  tween: Tween(begin: 0, end: 1),
                  builder: (_, v, child) => Opacity(
                    opacity: v,
                    child: Transform.translate(
                      offset: Offset(14 * (1 - v), 0),
                      child: Transform.scale(
                        scale: .96 + .04 * v,
                        child: child,
                      ),
                    ),
                  ),
                  child: ActionChip(
                    avatar: Icon(icons[name], size: 19),
                    label: Text(name),
                    onPressed: () => select(name),
                    backgroundColor: name == 'Cerrar sesión'
                        ? Theme.of(context).colorScheme.errorContainer
                        : null,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 22),
        ],
      ],
    );
  }
}
