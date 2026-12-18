part of 'main.dart';

bool get _canUpdate => Platform.isAndroid || Platform.isWindows;
final updaterProvider =
    ChangeNotifierProvider.family<UpdateController, Inventory>(
      (ref, db) => UpdateController(
        db,
        UpdateFeed(
          Platform.isAndroid ? UpdatePlatform.android : UpdatePlatform.windows,
        ),
      ),
    );

Future<Directory> _updateDirectory() async {
  final base = Platform.isAndroid
      ? await getTemporaryDirectory()
      : await getApplicationSupportDirectory();
  return Directory(path.join(base.path, 'FilamentUpdates'));
}

Future<String> _launchUpdate(File file, AppUpdate release) async {
  if (Platform.isAndroid && release.platform == UpdatePlatform.android) {
    const channel = MethodChannel('filament/updates');
    return await channel.invokeMethod<String>('install', {
          'version': release.version,
        }) ??
        'error';
  }
  if (Platform.isWindows && release.platform == UpdatePlatform.windows) {
    await Process.start(
      file.absolute.path,
      ['/FILAMENTUPDATE'],
      workingDirectory: file.parent.path,
      mode: ProcessStartMode.detached,
    );
    // Only after a successful launch. The installer waits for the host mutex.
    exit(0);
  }
  throw const UpdateError('Ta platforma nie obsługuje instalatora.');
}

enum UpdatePhase { idle, checking, downloading, installing }

class UpdateController extends ChangeNotifier {
  final Inventory db;
  final UpdateFeed feed;
  final UpdateTransport Function() transport;
  final Future<Directory> Function() directory;
  final Future<String> Function(File, AppUpdate) launch;
  UpdateController(
    this.db,
    this.feed, {
    this.transport = GithubTransport.new,
    this.directory = _updateDirectory,
    this.launch = _launchUpdate,
  }) {
    final prefs = db.local('updates');
    automatic = prefs?['automatic'] != false;
    final stamp = number(prefs?['checked']);
    if (stamp != null && prefs?['installed'] == feed.installed) {
      checked = DateTime.fromMillisecondsSinceEpoch(stamp);
      // A pending update should reappear on launch, even within the same day.
      if (prefs?['available'] == true) checked = null;
    }
  }

  AppUpdate? available;
  DateTime? checked;
  DateTime? _attempt;
  late bool automatic;
  File? ready;
  UpdateTransport? _source;
  bool _closed = false, _cancelled = false;
  String warning = '', message = '';
  int percent = 0;
  UpdatePhase phase = UpdatePhase.idle;
  bool get busy => phase != UpdatePhase.idle;

  void _emit() {
    if (!_closed) notifyListeners();
  }

  void _save() {
    if (!_closed) {
      db.remember('updates', {
        'installed': feed.installed,
        'automatic': automatic,
        'checked': ?checked?.millisecondsSinceEpoch,
        'available': available != null,
      });
    }
  }

  void setAutomatic(bool value) {
    automatic = value;
    _save();
    _emit();
    if (value) unawaited(wake());
  }

  Future<void> wake() async {
    if (!automatic || busy || _closed || ready != null) return;
    final now = DateTime.now();
    if (checked != null &&
        !checked!.isAfter(now) &&
        now.difference(checked!) < const Duration(days: 1)) {
      return;
    }
    if (_attempt != null &&
        now.difference(_attempt!) < const Duration(hours: 1)) {
      return;
    }
    await check();
  }

  String _reason(Object e) {
    if (e is UpdateError) return e.message;
    if (e is FileSystemException) {
      return 'Sprawdź wolne miejsce i dostęp do katalogu aktualizacji.';
    }
    if (e is PlatformException || e is ProcessException) {
      return 'Nie udało się otworzyć instalatora. Sprawdź uprawnienia systemowe.';
    }
    return 'Nie udało się połączyć z GitHubem. Sprawdź internet i spróbuj ponownie.';
  }

  Future<void> check() async {
    if (busy || _closed) return;
    _attempt = DateTime.now();
    phase = UpdatePhase.checking;
    message = warning = '';
    _emit();
    try {
      final source = _source = transport();
      final next = await feed.latest(source);
      if (_closed) return;
      if (next?.hash != available?.hash ||
          next?.version != available?.version) {
        ready = null;
      }
      available = next;
      checked = DateTime.now();
      _save();
    } catch (e) {
      warning = _reason(e);
    } finally {
      _finish();
    }
  }

  Future<void> download() async {
    final update = available;
    if (update == null || busy || _closed) return;
    _cancelled = false;
    message = warning = '';
    percent = 0;
    phase = UpdatePhase.downloading;
    _emit();
    try {
      final source = _source = transport();
      final staged = await stageUpdate(update, await directory(), source, (n) {
        final next = n * 100 ~/ update.size;
        if (percent != next) {
          percent = next;
          _emit();
        }
      }, () => _cancelled || _closed);
      if (!_cancelled && !_closed) ready = staged;
    } catch (e) {
      if (!_cancelled) warning = _reason(e);
    } finally {
      _finish();
    }
  }

  void cancel() {
    if (phase != UpdatePhase.downloading) return;
    _cancelled = true;
    message = 'Anulowano pobieranie.';
    _source?.close();
    _emit();
  }

  Future<void> install() async {
    final update = available, file = ready;
    if (update == null || file == null || busy || _closed) return;
    phase = UpdatePhase.installing;
    message = warning = '';
    _emit();
    try {
      // Recheck the file after the user has left the screen or granted permission.
      try {
        await verifyPackage(file, update);
      } catch (_) {
        ready = null;
        throw const UpdateError(
          'Plik wygasł lub został zmieniony. Pobierz aktualizację ponownie.',
        );
      }
      if (_closed) return;
      final result = await launch(file, update);
      if (result == 'permission') {
        message =
            'Zezwól aplikacji Filament na instalowanie aplikacji, wróć tutaj i wybierz „Zainstaluj”.';
      } else if (result == 'opened') {
        message =
            'Potwierdź aktualizację w oknie systemowym. Po anulowaniu możesz spróbować ponownie.';
      } else {
        warning = 'System odrzucił pakiet. Sprawdź zgodność wersji i podpisu.';
      }
    } catch (e) {
      warning = _reason(e);
    } finally {
      _finish();
    }
  }

  void _finish() {
    _source?.close();
    _source = null;
    phase = UpdatePhase.idle;
    _emit();
  }

  @override
  void dispose() {
    _closed = true;
    _source?.close();
    super.dispose();
  }
}

class UpdatePanel extends ConsumerWidget {
  final Inventory db;
  // Compact mode is used on the welcome screen and the dashboard.
  final bool compact, hideIfCurrent;
  const UpdatePanel(
    this.db, {
    super.key,
    this.compact = false,
    this.hideIfCurrent = false,
  });
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(updaterProvider(db));
    final release = c.available;
    if (compact) {
      if (hideIfCurrent && release == null) return const SizedBox.shrink();
      return Center(
        child: TextButton.icon(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Aktualizacje')),
                body: SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 630),
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [UpdatePanel(db)],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          icon: const Icon(Icons.system_update_alt_outlined),
          label: Text(
            release == null
                ? 'Aktualizacje • $filamentVersion'
                : 'Dostępna aktualizacja • ${release.version}',
          ),
        ),
      );
    }
    final android = c.feed.platform == UpdatePlatform.android;
    final downloading = c.phase == UpdatePhase.downloading;
    return panel(
      stack([
        heading('Aktualizacje aplikacji'),
        dim(
          'Zainstalowano Filament ${c.feed.installed} • ${android ? 'Android' : 'Windows x64'}',
        ),
        if (release != null) ...[
          badge(
            'Nowa wersja ${release.version} • ${(release.size / 1048576).toStringAsFixed(1).replaceAll('.', ',')} MB',
          ),
          if (c.ready != null)
            dim(
              'Zweryfikowano podpis wydania i zgodność pliku. ${android ? 'Potwierdź instalację w Androidzie.' : 'Filament zamknie się i uruchomi ponownie po aktualizacji.'}',
            )
          else
            dim(
              'Filament pobierze pakiet z GitHuba i sprawdzi podpis. Instalację potwierdzisz osobno.',
            ),
        ] else if (c.checked != null && !c.busy && c.warning.isEmpty)
          badge('Masz najnowszą wersję'),
        if (c.busy) ...[
          LinearProgressIndicator(
            value: downloading && c.percent < 100 ? c.percent / 100 : null,
            color: lime,
          ),
          dim(switch (c.phase) {
            UpdatePhase.checking => 'Sprawdzam dostępność aktualizacji…',
            UpdatePhase.downloading =>
              c.percent < 100
                  ? 'Pobieranie • ${c.percent}%'
                  : 'Sprawdzam plik…',
            _ => 'Otwieram instalator…',
          }),
        ],
        if (c.warning.isNotEmpty) notice(c.warning),
        if (c.message.isNotEmpty) dim(c.message),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          children: [
            if (downloading)
              OutlinedButton(
                onPressed: c.cancel,
                child: const Text('Anuluj pobieranie'),
              ),
            if (release != null && !c.busy)
              FilledButton.icon(
                icon: Icon(
                  c.ready == null
                      ? Icons.download_outlined
                      : Icons.system_update_alt,
                ),
                label: Text(
                  c.ready == null
                      ? 'Przygotuj aktualizację'
                      : android
                      ? 'Zainstaluj'
                      : 'Zainstaluj i uruchom ponownie',
                ),
                onPressed: () async {
                  if (c.ready == null) {
                    await c.download();
                    return;
                  }
                  final monitor = ref.read(monitorProvider);
                  if (monitor.live.printing && !monitor.demo) {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Trwa wydruk'),
                        content: const Text(
                          'Aktualizacja przerwie monitorowanie i może utrudnić rozliczenie zużycia. Drukarka będzie dalej drukować.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Później'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Zainstaluj teraz'),
                          ),
                        ],
                      ),
                    );
                    if (ok != true || !context.mounted) return;
                  }
                  await c.install();
                },
              ),
            if (!c.busy)
              OutlinedButton.icon(
                onPressed: c.check,
                icon: const Icon(Icons.refresh),
                label: const Text('Sprawdź aktualizacje'),
              ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: txt('Sprawdzaj automatycznie', 15),
          subtitle: dim(
            'Raz dziennie podczas działania aplikacji. Pobieranie tylko na żądanie.',
          ),
          value: c.automatic,
          onChanged: c.setAutomatic,
        ),
        if (c.checked != null)
          dim(
            'Ostatnie sprawdzenie • ${DateFormat('dd.MM.yyyy HH:mm').format(c.checked!)}',
          ),
      ], distance: 12),
    );
  }
}
