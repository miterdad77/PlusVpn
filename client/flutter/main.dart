import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:yaml/yaml.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sing_box/sing_box.dart';
import 'package:share_plus/share_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SingBox.instance.initialize(const SingBoxOptions(
    android: SingBoxAndroidOptions(notificationTitle: 'PlusVPN', stopActionTitle: 'Disconnect'),
  ));
  runApp(const PlusVpnApp());
}

final ValueNotifier<String> appPaletteNotifier = ValueNotifier<String>('harmony');
final ValueNotifier<ThemeMode> appThemeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.system);

ColorScheme _appColorScheme(Brightness brightness, String palette) {
  final seed = switch (palette) {
    'harmony' => const Color(0xFF153B46),
    'ocean' => const Color(0xFF07333D),
    'rose' => const Color(0xFFE91D44),
    'warm' => const Color(0xFFE45B43),
    'mixed' => const Color(0xFF7558C8),
    _ => const Color(0xFF2768D8),
  };
  final base = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
  return switch (palette) {
    'harmony' => base.copyWith(secondary: const Color(0xFF4B91B8), tertiary: const Color(0xFFE16B72), surface: brightness == Brightness.light ? const Color(0xFFF6F2ED) : const Color(0xFF17272D)),
    'ocean' => base.copyWith(secondary: const Color(0xFF7EB3CC), tertiary: const Color(0xFF418FA9), surface: brightness == Brightness.light ? const Color(0xFFF7FAFC) : const Color(0xFF101F27)),
    'rose' => base.copyWith(secondary: const Color(0xFFF68CA7), tertiary: const Color(0xFF982E44), surface: brightness == Brightness.light ? const Color(0xFFFAFAFA) : const Color(0xFF21171A)),
    'warm' => base.copyWith(secondary: const Color(0xFFFF9A45), tertiary: const Color(0xFFB83B52)),
    'mixed' => base.copyWith(secondary: const Color(0xFFE17B63), tertiary: const Color(0xFF287D9B)),
    _ => base.copyWith(secondary: const Color(0xFF20A6A6), tertiary: const Color(0xFF7257C8)),
  };
}

ThemeData _appTheme(Brightness brightness, String palette) {
  final scheme = _appColorScheme(brightness, palette);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    brightness: brightness,
  );
}

class PlusVpnApp extends StatefulWidget {
  const PlusVpnApp({super.key});
  @override
  State<PlusVpnApp> createState() => _PlusVpnAppState();
}

class _PlusVpnAppState extends State<PlusVpnApp> {
  @override
  void initState() {
    super.initState();
    _restoreAppearance();
  }

  Future<void> _restoreAppearance() async {
    final prefs = await SharedPreferences.getInstance();
    appPaletteNotifier.value = prefs.getString('plusvpn.appearance.palette') ?? 'harmony';
    final mode = prefs.getString('plusvpn.appearance.mode') ?? 'system';
    appThemeModeNotifier.value = switch (mode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([appPaletteNotifier, appThemeModeNotifier]),
    builder: (context, _) => MaterialApp(
      title: 'PlusVPN',
      debugShowCheckedModeBanner: false,
      theme: _appTheme(Brightness.light, appPaletteNotifier.value),
      darkTheme: _appTheme(Brightness.dark, appPaletteNotifier.value),
      themeMode: appThemeModeNotifier.value,
      supportedLocales: const [Locale('en'), Locale('fa')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: const AppStartupSplash(),
    ),
  );
}


// Startup branding: a two-second white splash with the project mark and title.
class AppStartupSplash extends StatefulWidget {
  const AppStartupSplash({super.key});
  @override
  State<AppStartupSplash> createState() => _AppStartupSplashState();
}

class _AppStartupSplashState extends State<AppStartupSplash> {
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const DashboardScreen()),
      );
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
    backgroundColor: const Color(0xFFED1945),
    body: Center(child: PlusVpnMark(size: 260)),
  );
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _powerPulseController;
  StreamSubscription<SingBoxConnectionStatus>? _tunnelSubscription;
  StreamSubscription<List<SingBoxOutboundGroup>>? _groupsSubscription;
  StreamSubscription<SingBoxConnectionStats>? _statsSubscription;
  List<SingBoxOutboundGroup> _liveGroups = [];
  SingBoxConnectionStats? _liveStats;
  final List<double> _uploadHistory = [];
  final List<double> _downloadHistory = [];
  bool connected = false, persian = false, _tunnelRequestInProgress = false, hasProfile = false;
  bool _tunnelStateKnown = false;
  int _activeTab = 0;
  final List<Map<String, String>> _runtimeLogs = [];
  static const FlutterSecureStorage _secureStore = FlutterSecureStorage();
  static const String _profileSecretKey = 'plusvpn.profile.content.v1';
  static const String _profilesSecretKey = 'plusvpn.profiles.bundle.v1';
  final List<Map<String, String>> _savedProfiles = [];
  final Map<String, String> _savedProfilePingResults = {};
  final Set<String> _savedProfilePingsInProgress = {};
  bool _pingingAllSavedProfiles = false;
  static const String _profileMetaKey = 'plusvpn.profile.metadata.v1';
  static const String _languageKey = 'plusvpn.language.persian';

  Future<void> _restoreLocalData() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final savedLanguage = preferences.getBool(_languageKey);
      // Restore Android split-tunneling rules independently from profile data.
      try {
        final savedApps = preferences.getStringList(_appRoutingPackagesKey);
        if (Platform.isAndroid && savedApps != null) {
          final installed = await _appRoutingChannel.invokeListMethod<Map>('getLaunchableApps') ?? [];
          final allPackages = installed.map((a) => a['packageName'] as String).toSet();
          final chosen = allPackages.intersection(savedApps.toSet());
          final bypass = preferences.getBool(_appRoutingModeKey) ?? false;
          final routed = bypass ? allPackages.difference(chosen).toList() : chosen.toList();
          if (routed.isNotEmpty) await SingBox.instance.setProxyApps(routed);
        }
      } catch (routingError) {
        _recordLog('WARN', 'Could not restore Android app routing: $routingError');
      }
      final metadataText = preferences.getString(_profileMetaKey);
      final bundleText = await _secureStore.read(key: _profilesSecretKey);
      final legacyContent = await _secureStore.read(key: _profileSecretKey);
      final metadata = metadataText == null ? null : jsonDecode(metadataText);
      if (bundleText != null) {
        final decoded = jsonDecode(bundleText);
        if (decoded is List) for (final item in decoded) {
          if (item is Map && item['name'] is String && item['format'] is String && item['content'] is String) {
            _savedProfiles.add({'name': item['name'], 'format': item['format'], 'content': item['content'], if (item['group'] is String) 'group': item['group'] as String});
          }
        }
      }
      if (_savedProfiles.isEmpty && legacyContent != null && legacyContent.isNotEmpty && metadata is Map) {
        _savedProfiles.add({'name': metadata['name'] is String ? metadata['name'] as String : 'Saved profile', 'format': metadata['format'] is String ? metadata['format'] as String : 'yaml', 'content': legacyContent});
      }
      if (!mounted) return;
      setState(() {
        if (savedLanguage != null) persian = savedLanguage;
        final preferred = metadata is Map && metadata['name'] is String ? metadata['name'] as String : null;
        final selected = _savedProfiles.where((p) => p['name'] == preferred).firstOrNull ?? (_savedProfiles.isNotEmpty ? _savedProfiles.first : null);
        if (selected != null) {
          selectedProfile = selected['name']!; _profileFormat = selected['format']!; _profileContent = selected['content']!;
          hasProfile = _validateProfile(_profileContent!, _profileFormat);
          if (hasProfile) _refreshConfigurations(_profileContent!, _profileFormat);
        }
        if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected';
      });
      await _persistProfile();
      _recordLog('INFO', 'Saved profiles restored');
    } catch (error) {
      if (mounted) { _recordLog('ERROR', 'Could not restore local profile data: $error'); showPlusVpnMessage(tr('Could not load saved profile data', 'بازیابی اطلاعات پروفایل ذخیره‌شده ممکن نشد')); }
    }
  }

  Future<void> _persistProfile({String? previousContent}) async {
    try {
      if (hasProfile && _profileContent != null) {
        // Update only the exact active record (or its previous content when an
        // edit changes the body). Never use a name-only match: distinct profiles
        // can legitimately arrive with the same filename or subscription name.
        var targetIndex = _savedProfiles.indexWhere((p) => p['content'] == _profileContent);
        if (targetIndex < 0 && previousContent != null) {
          targetIndex = _savedProfiles.indexWhere((p) => p['content'] == previousContent);
        }
        final existingGroup = targetIndex >= 0 ? _savedProfiles[targetIndex]['group'] : null;
        final record = {'name': selectedProfile, 'format': _profileFormat, 'content': _profileContent!, if (existingGroup != null && existingGroup.isNotEmpty) 'group': existingGroup};
        if (targetIndex >= 0) {
          _savedProfiles[targetIndex] = record;
        } else {
          _savedProfiles.add(record);
        }
      }
      await _secureStore.write(key: _profilesSecretKey, value: jsonEncode(_savedProfiles));
      if (hasProfile && _profileContent != null) {
        await _secureStore.write(key: _profileSecretKey, value: _profileContent);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_profileMetaKey, jsonEncode({'name': selectedProfile, 'format': _profileFormat}));
      } else {
        await _secureStore.delete(key: _profileSecretKey);
        final prefs = await SharedPreferences.getInstance(); await prefs.remove(_profileMetaKey);
      }
    } catch (error) {
      _recordLog('ERROR', 'Could not persist profile securely: $error');
      if (mounted) showPlusVpnMessage(tr('Profile changed but secure saving failed', 'پروفایل تغییر کرد اما ذخیره امن ناموفق بود'));
    }
  }

  Future<void> _switchSavedProfile(Map<String, String> profile) async {
    if (connected) { showPlusVpnMessage(tr('Disconnect before switching profiles', 'برای تغییر پروفایل ابتدا اتصال را قطع کنید')); return; }
    _runtimeServerConfigs = [];
    setState(() {
      selectedProfile = profile['name']!; _profileFormat = profile['format']!; _profileContent = profile['content']!;
      hasProfile = _validateProfile(_profileContent!, _profileFormat); _refreshConfigurations(_profileContent!, _profileFormat);
    });
    await _persistProfile();
    showPlusVpnMessage(tr('Active profile switched', 'پروفایل فعال تغییر کرد'));
  }

  void _showDashboardQuickSheet({required bool profiles}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SafeArea(
        child: Container(
          height: MediaQuery.sizeOf(sheetContext).height * .62,
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(width: 38, height: 4, decoration: BoxDecoration(color: const Color(0xFFD8DDE7), borderRadius: BorderRadius.circular(4))),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                child: Row(children: [
                  Icon(profiles ? Icons.description_outlined : Icons.language, color: const Color(0xFF526DDB)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(profiles ? tr('Quick profile access', 'دسترسی سریع پروفایل‌ها') : tr('Quick proxy access', 'دسترسی سریع پروکسی‌ها'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                ]),
              ),
              const Divider(height: 1),
              Expanded(child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: profiles ? [
                  ListTile(leading: const Icon(Icons.swap_horiz), title: Text(tr('Switch saved profile', 'انتخاب پروفایل ذخیره‌شده')), subtitle: Text(selectedProfile), onTap: () { Navigator.pop(sheetContext); _showSavedProfiles(); }),
                  ListTile(leading: const Icon(Icons.add_circle_outline), title: Text(tr('Import profile', 'وارد کردن پروفایل')), onTap: () { Navigator.pop(sheetContext); _showAddProfileOptions(); }),
                  ListTile(leading: const Icon(Icons.manage_accounts_outlined), title: Text(tr('Open profile manager', 'رفتن به مدیریت پروفایل‌ها')), onTap: () { Navigator.pop(sheetContext); setState(() => _activeTab = 2); }),
                  if (_savedProfiles.isNotEmpty) ...[
        const SizedBox(height: 7),
        dashboardPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.folder_copy_outlined, tr('All manual configs', 'همه کانفیگ‌های دستی'))),
            Text('${_savedProfiles.fold<int>(0, (total, profile) => total + _dashboardConfigsForProfile(profile).length)}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 5),
          Text(tr('Tap any server to load its saved profile and select that config. If disconnected it becomes selected for the next connect; if connected the engine attempts an immediate switch.', 'روی هر سرور بزنید تا پروفایل ذخیره‌شده بارگذاری و همان کانفیگ انتخاب شود. در حالت قطع، برای اتصال بعدی انتخاب می‌شود؛ هنگام اتصال، موتور تلاش می‌کند فوراً تغییر دهد.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          const SizedBox(height: 7),
          for (final profile in _savedProfiles) ...[
            Padding(padding: const EdgeInsets.only(top: 6, bottom: 3), child: Row(children: [
              Icon(profile['content'] == _profileContent ? Icons.folder_open : Icons.folder_outlined, size: 16, color: const Color(0xFF526DDB)),
              const SizedBox(width: 6),
              Expanded(child: Text(profile['name'] ?? tr('Manual profile', 'پروفایل دستی'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
              Text('${_dashboardConfigsForProfile(profile).length} ${tr('servers', 'سرور')}', style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
            ])),
            for (var i = 0; i < _dashboardConfigsForProfile(profile).length; i++)
              InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () => _selectSavedProfileConfig(profile, i),
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 1),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  decoration: BoxDecoration(color: profile['content'] == _profileContent && i == _selectedConfigurationIndex ? const Color(0xFFE9ECFF) : const Color(0xFFF9FAFF), borderRadius: BorderRadius.circular(9)),
                  child: Row(children: [
                    CountryFlag(emoji: _flagEmoji(_dashboardConfigsForProfile(profile)[i]['country'] ?? _countryFromConfigName(_dashboardConfigsForProfile(profile)[i]['name'])), width: 26, height: 18),
                    const SizedBox(width: 7),
                    Expanded(child: Text(_dashboardConfigsForProfile(profile)[i]['name'] ?? 'Config ${i + 1}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600))),
                    Text('${_dashboardConfigsForProfile(profile)[i]['host'] ?? ''}${_dashboardConfigsForProfile(profile)[i]['port'] == null ? '' : ':${_dashboardConfigsForProfile(profile)[i]['port']}'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, color: Colors.blueGrey)),
                    const SizedBox(width: 5),
                    Icon(profile['content'] == _profileContent && i == _selectedConfigurationIndex ? Icons.radio_button_checked : Icons.radio_button_unchecked, size: 15, color: profile['content'] == _profileContent && i == _selectedConfigurationIndex ? const Color(0xFF526DDB) : Colors.blueGrey),
                  ]),
                ),
              ),
          ],
          const SizedBox(height: 3),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () => setState(() => _activeTab = 2), icon: const Icon(Icons.manage_accounts_outlined, size: 16), label: Text(tr('Manage profiles', 'مدیریت پروفایل‌ها'))),
        ])),
      ],
      if (_configurations.isNotEmpty) ...[
                    const Divider(),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6), child: Text(tr('Imported endpoints', 'اتصال‌های واردشده'), style: const TextStyle(color: Colors.blueGrey, fontWeight: FontWeight.w700))),
                    for (var index = 0; index < _configurations.length; index++)
                      ListTile(leading: CountryFlag(emoji: _flagEmoji(_configurations[index]['country']), width: 36, height: 24), title: Text(_configurations[index]['name'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis), trailing: index == _selectedConfigurationIndex ? const Icon(Icons.check_circle, color: Color(0xFF16A765)) : null, onTap: () { Navigator.pop(sheetContext); _selectConfiguration(index); }),
                  ],
                ],
              )),
            ],
          ),
        ),
      ),
    );
  }

  void _showSavedProfiles() {
    showModalBottomSheet<void>(context: context, isScrollControlled: true,
      builder: (ctx) => SafeArea(child: SizedBox(height: MediaQuery.of(ctx).size.height * .65,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(18), child: Text(tr('Saved profiles', 'پروفایل‌های ذخیره‌شده'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          const Divider(height: 1),
          Expanded(child: _savedProfiles.isEmpty ? Center(child: Text(tr('No saved profiles', 'پروفایل ذخیره‌شده‌ای نیست'))) :
            ListView.builder(itemCount: _savedProfiles.length, itemBuilder: (_, i) {
              final p = _savedProfiles[i]; final active = p['content'] == _profileContent;
              return ListTile(leading: Icon(active ? Icons.radio_button_checked : Icons.insert_drive_file_outlined),
                title: Text(p['name']!, maxLines: 1, overflow: TextOverflow.ellipsis), subtitle: Text(p['format']!.toUpperCase()),
                trailing: active ? Text(tr('Active', 'فعال')) : IconButton(icon: const Icon(Icons.delete_outline, color: Color(0xFFED1844)), tooltip: tr('Delete saved profile', 'حذف پروفایل ذخیره‌شده'), onPressed: () => _deleteSavedProfile(p)),
                onTap: () { Navigator.pop(ctx); if (!active) _switchSavedProfile(p); },);
            })),
          Padding(padding: const EdgeInsets.all(12), child: FilledButton.icon(onPressed: () { Navigator.pop(ctx); _showAddProfileOptions(); },
            icon: const Icon(Icons.add), label: Text(tr('Import another profile', 'وارد کردن پروفایل دیگر')))),
        ]))));
  }

  Future<void> _deleteSavedProfile(Map<String, String> profile) async {
    if (profile['content'] == _profileContent) {
      showPlusVpnMessage(tr('Delete the active profile from the profile menu', 'پروفایل فعال را از منوی پروفایل حذف کنید'));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Delete saved profile?', 'حذف پروفایل ذخیره‌شده؟')),
        content: Text(tr('This removes this profile from local secure storage.', 'این پروفایل از حافظه امن محلی حذف می‌شود.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'انصراف'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Delete', 'حذف'), style: const TextStyle(color: Color(0xFFED1844)))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _savedProfiles.removeWhere((p) => p['content'] == profile['content']));
    await _persistProfile();
    showPlusVpnMessage(tr('Saved profile deleted', 'پروفایل ذخیره‌شده حذف شد'));
  }

  Future<void> _persistLanguage() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool(_languageKey, persian);
    } catch (error) {
      _recordLog('ERROR', 'Could not save language preference: $error');
    }
  }
  void _recordLog(String level, String message) {
    _runtimeLogs.insert(0, {'time': DateTime.now().toIso8601String(), 'level': level, 'message': message});
    if (_runtimeLogs.length > 500) _runtimeLogs.removeLast();
    if (mounted) setState(() {});
  }
  Future<void> _exportLogs() async {
    final textData = _runtimeLogs.map((e) => '${e['time']} [${e['level']}] ${e['message']}').join('\n');
    try {
      final path = await FilePicker.platform.saveFile(dialogTitle: tr('Export logs', 'ذخیره گزارش‌ها'), fileName: 'plusvpn-logs.txt', type: FileType.custom, allowedExtensions: ['txt'], bytes: Uint8List.fromList(utf8.encode(textData)));
      if (mounted && path != null) showPlusVpnMessage(tr('Logs exported', 'گزارش‌ها ذخیره شدند'));
    } catch (_) { if (mounted) showPlusVpnMessage(tr('Could not export logs', 'ذخیره گزارش‌ها ممکن نشد')); }
  }

  @override
  void initState() {
    super.initState();
    _powerPulseController = AnimationController(vsync: this, duration: const Duration(seconds: 4));
    _restoreLocalData();
    // The app entry point initializes sing-box before runApp. Keeping this guard
    // also lets widget tests and preview hosts render the UI without native VPN channels.
    if (SingBox.instance.isInitialized) {
      _statsSubscription = SingBox.instance.watchConnectionStats().listen((stats) {
        if (!mounted) return;
        setState(() {
          _liveStats = stats;
          _uploadHistory.add(stats.uploadSpeed.toDouble());
          _downloadHistory.add(stats.downloadSpeed.toDouble());
          if (_uploadHistory.length > 36) _uploadHistory.removeAt(0);
          if (_downloadHistory.length > 36) _downloadHistory.removeAt(0);
        });
      }, onError: (Object error) => _recordLog('WARNING', 'Live traffic stats unavailable: $error'));
      _groupsSubscription = SingBox.instance.watchGroups().listen((groups) {
        if (mounted) setState(() => _liveGroups = groups);
      }, onError: (Object error) => _recordLog('WARNING', 'Could not read live proxy groups: $error'));
      _tunnelSubscription = SingBox.instance.watchConnectionStatus().listen(
        (status) {
          if (!mounted) return;
          final next = status == SingBoxConnectionStatus.connected;
          final changed = connected != next;
          setState(() {
            connected = next;
            _tunnelStateKnown = true;
            if (!next) {
              _activeConfigurationIndex = -1;
            } else if (_activeConfigurationIndex < 0 && _selectedConfigurationIndex < _configurations.length) {
              _activeConfigurationIndex = _selectedConfigurationIndex;
            }
          });
          if (changed) _recordLog(next ? 'INFO' : 'WARNING', next ? 'sing-box VPN connected' : 'sing-box VPN disconnected');
        },
        onError: (Object error) {
          _recordLog('ERROR', 'sing-box status stream failed: $error');
          if (mounted) setState(() => _tunnelStateKnown = false);
        },
      );
    }
  }

  @override
  void dispose() {
    _tunnelSubscription?.cancel();
    _groupsSubscription?.cancel();
    _statsSubscription?.cancel();
    _powerPulseController.dispose();
    super.dispose();
  }

  Future<void> _toggleTunnel() async {
    if (!_tunnelStateKnown) {
      showPlusVpnMessage(tr('Waiting for sing-box VPN status', 'در انتظار وضعیت موتور sing-box'));
      return;
    }
    if (!connected && !hasProfile) {
      showPlusVpnMessage(tr('Import a profile before connecting', 'برای اتصال ابتدا یک پروفایل وارد کنید'));
      return;
    }
    if (_tunnelRequestInProgress) return;
    setState(() => _tunnelRequestInProgress = true);
    _recordLog('INFO', connected ? 'sing-box disconnect requested' : 'sing-box connect requested for $selectedProfile');
    try {
      if (connected) {
        await SingBox.instance.disconnect();
      } else {
        final servers = await SingBox.instance.importServerConfigs(_profileContent!);
        if (servers.isEmpty) throw const FormatException('No supported servers found in the profile.');
        _runtimeServerConfigs = servers;
        final selectedId = _selectedConfigurationIndex >= 0 && _selectedConfigurationIndex < servers.length
            ? servers[_selectedConfigurationIndex].id
            : null;
        await SingBox.instance.connectToServers(servers, selectedId: selectedId);
        if (mounted) setState(() => _activeConfigurationIndex = _selectedConfigurationIndex);
      }
    } on SingBoxException catch (error) {
      _recordLog('ERROR', 'sing-box operation failed: ${error.message}');
      if (mounted) showPlusVpnMessage(error.message);
    } catch (error) {
      _recordLog('ERROR', 'sing-box operation failed: $error');
      if (mounted) showPlusVpnMessage(error.toString());
    } finally {
      if (mounted) setState(() => _tunnelRequestInProgress = false);
    }
  }
  String selectedProfile = 'No profile selected';
  String? _profileContent;
  String _profileFormat = 'yaml';
  List<Map<String, String>> _configurations = [];
  List<SingBoxServerConfig> _runtimeServerConfigs = [];
  int _selectedConfigurationIndex = 0;
  int _activeConfigurationIndex = -1;
  String _proxySearch = '';

  int get _dashboardConfigurationIndex {
    final index = connected ? _activeConfigurationIndex : _selectedConfigurationIndex;
    return index >= 0 && index < _configurations.length ? index : -1;
  }

  String? get _selectedCountryCode {
    final index = _dashboardConfigurationIndex;
    if (index < 0) return null;
    return _configurations[index]['country'];
  }

  String? _countryCodeFrom(dynamic value) {
    if (value == null) return null;
    final upper = value.toString().trim().toUpperCase();
    if (RegExp(r'^[A-Z]{2}$').hasMatch(upper)) return upper;
    const names = <String, String>{
      'UNITED STATES': 'US', 'USA': 'US', 'AMERICA': 'US',
      'UNITED KINGDOM': 'GB', 'UK': 'GB', 'BRITAIN': 'GB',
      'GERMANY': 'DE', 'DEUTSCHLAND': 'DE', 'NETHERLANDS': 'NL',
      'HOLLAND': 'NL', 'FRANCE': 'FR', 'CANADA': 'CA', 'JAPAN': 'JP',
      'SINGAPORE': 'SG', 'TURKEY': 'TR', 'TÜRKIYE': 'TR', 'TURKIYE': 'TR',
      'SWITZERLAND': 'CH', 'SWEDEN': 'SE', 'FINLAND': 'FI', 'NORWAY': 'NO',
      'ITALY': 'IT', 'SPAIN': 'ES', 'AUSTRALIA': 'AU', 'RUSSIA': 'RU',
      'RUSSIAN FEDERATION': 'RU', 'POLAND': 'PL',
      'UNITED ARAB EMIRATES': 'AE', 'UAE': 'AE', 'HONG KONG': 'HK',
      'SOUTH KOREA': 'KR', 'KOREA': 'KR', 'INDIA': 'IN', 'BRAZIL': 'BR',
    };
    return names[upper];
  }

  List<Map<String, String>> _extractProxyGroups(String content, String format) {
    if (format == 'conf') return [];
    try {
      final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
      if (decoded is! Map) return [];
      dynamic rawGroups;
      for (final entry in decoded.entries) {
        if (entry.key.toString().toLowerCase().replaceAll('_', '-') == 'proxy-groups') {
          rawGroups = entry.value;
          break;
        }
      }
      if (rawGroups is! List) {
        final outbounds = decoded['outbounds'];
        if (outbounds is List) {
          rawGroups = outbounds.where((item) =>
              item is Map && ['selector', 'urltest'].contains(item['type']?.toString())).toList();
        }
      }
      if (rawGroups is! List) return [];
      return rawGroups.whereType<Map>().map((group) => {
        'name': (group['name'] ?? 'Proxy Group').toString(),
        'type': (group['type'] ?? 'select').toString(),
        'members': group['proxies'] is List
            ? (group['proxies'] as List).map((e) => e.toString()).join(', ')
            : group['outbounds'] is List
                ? (group['outbounds'] as List).map((e) => e.toString()).join(', ')
                : '',
      }).toList();
    } catch (_) { return []; }
  }

  List<Map<String, String>> _extractConfigurations(dynamic decoded) {
    dynamic rawList;
    if (decoded is Map) rawList = decoded['proxies'] ?? decoded['outbounds'];
    if (decoded is List) rawList = decoded;
    if (rawList is! List) return [];
    final result = <Map<String, String>>[];
    for (var i = 0; i < rawList.length; i++) {
      final item = rawList[i];
      if (item is! Map) continue;
      dynamic read(Iterable<String> keys) {
        for (final entry in item.entries) {
          if (keys.contains(entry.key.toString().toLowerCase())) return entry.value;
        }
        return null;
      }
      final type = (read(['type']) ?? '').toString().toLowerCase();
      const nonProxyTypes = {'selector', 'urltest', 'direct', 'block', 'dns', 'reject', 'dns-out'};
      if (nonProxyTypes.contains(type)) continue;
      final host = read(['server', 'address', 'host', 'ip']);
      if (host == null || host.toString().trim().isEmpty) continue;
      final name = (read(['name', 'tag', 'remarks']) ?? 'Config ${i + 1}').toString();
      final metadataCountry = _countryCodeFrom(read(['country_code', 'country', 'countrycode', 'region']));
      final country = metadataCountry ?? _countryFromConfigName(name);
      final port = read(['server_port', 'port']);
      result.add({
        'name': name,
        if (country != null) 'country': country,
        if (host is String && host.trim().isNotEmpty) 'host': host.trim(),
        if (port != null && int.tryParse(port.toString()) != null) 'port': port.toString(),
        'ping': '— ms',
      });
    }
    return result;
  }

  void _refreshConfigurations(String content, String format) {
    _activeConfigurationIndex = -1;
    final links = _normalizeShareLinkSubscription(content);
    if (links != null) {
      _configurations = links.split('\n').map((line) {
        final uri = Uri.tryParse(line);
        var name = uri?.fragment.isNotEmpty == true
            ? Uri.decodeComponent(uri!.fragment)
            : "${uri?.scheme.toUpperCase() ?? 'Proxy'} ${uri?.host ?? ''}".trim();
        var host = uri?.host ?? '';
        var port = uri?.hasPort == true ? uri!.port.toString() : '';
        if (uri?.scheme.toLowerCase() == 'vmess') {
          try {
            final encoded = uri!.host.isNotEmpty ? uri.host : uri.path.replaceAll('/', '');
            final normalized = encoded.replaceAll('-', '+').replaceAll('_', '/');
            final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
            final decoded = jsonDecode(utf8.decode(base64.decode(padded)));
            if (decoded is Map) {
              host = (decoded['add'] ?? '').toString();
              port = (decoded['port'] ?? '').toString();
              name = (decoded['ps'] ?? name).toString();
            }
          } catch (_) {}
        }
        return {
          'name': name.isEmpty ? 'Proxy server' : name,
          if (host.isNotEmpty) 'host': host,
          if (port.isNotEmpty) 'port': port,
          'ping': '— ms',
        };
      }).toList();
      _selectedConfigurationIndex = 0;
      return;
    }
    if (format == 'conf') {
      final endpoint = RegExp(
        r'^\s*Endpoint\s*=\s*(.+?)\s*$',
        multiLine: true,
      ).firstMatch(content)?.group(1)?.trim();
      if (endpoint == null || endpoint.isEmpty) {
        _configurations = [];
      } else {
        final separator = endpoint.lastIndexOf(':');
        final host = separator > 0 ? endpoint.substring(0, separator) : endpoint;
        final port = separator > 0 ? endpoint.substring(separator + 1) : '';
        _configurations = [{
          'name': selectedProfile,
          'host': host.replaceAll(RegExp(r'^\[|\]$'), ''),
          if (int.tryParse(port) != null) 'port': port,
          'ping': '— ms',
        }];
      }
      _selectedConfigurationIndex = 0;
      return;
    }
    try {
      final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
      _configurations = _extractConfigurations(decoded);
      _selectedConfigurationIndex = 0;
    } catch (_) {
      _configurations = [];
      _selectedConfigurationIndex = 0;
    }
  }

  List<Map<String, String>> _dashboardConfigsForProfile(Map<String, String> profile) {
    final content = profile['content'] ?? '';
    final format = profile['format'] ?? 'yaml';
    final links = _normalizeShareLinkSubscription(content);
    if (links != null) {
      return links.split('\n').map((line) {
        final uri = Uri.tryParse(line);
        var name = uri?.fragment.isNotEmpty == true ? Uri.decodeComponent(uri!.fragment) : '${uri?.scheme.toUpperCase() ?? 'Proxy'} ${uri?.host ?? ''}'.trim();
        var host = uri?.host ?? '';
        var port = uri?.hasPort == true ? uri!.port.toString() : '';
        if (uri?.scheme.toLowerCase() == 'vmess') {
          try {
            final encoded = uri!.host.isNotEmpty ? uri.host : uri.path.replaceAll('/', '');
            final normalized = encoded.replaceAll('-', '+').replaceAll('_', '/');
            final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
            final decoded = jsonDecode(utf8.decode(base64.decode(padded)));
            if (decoded is Map) { host = (decoded['add'] ?? '').toString(); port = (decoded['port'] ?? '').toString(); name = (decoded['ps'] ?? name).toString(); }
          } catch (_) {}
        }
        return {'name': name.isEmpty ? 'Proxy server' : name, if (host.isNotEmpty) 'host': host, if (port.isNotEmpty) 'port': port, 'ping': '— ms'};
      }).toList();
    }
    if (format == 'conf') {
      final endpoint = RegExp(r'^\s*Endpoint\s*=\s*(.+?)\s*
    final normalized = name.toUpperCase().replaceAll(RegExp(r'[^A-Z]+'), ' ');
    const aliases = <String, String>{
      'GERMANY': 'DE', 'DEUTSCHLAND': 'DE', 'USA': 'US', 'UNITED STATES': 'US',
      'AMERICA': 'US', 'UK': 'GB', 'UNITED KINGDOM': 'GB', 'BRITAIN': 'GB',
      'FRANCE': 'FR', 'NETHERLANDS': 'NL', 'HOLLAND': 'NL', 'JAPAN': 'JP',
      'SINGAPORE': 'SG', 'CANADA': 'CA', 'TURKEY': 'TR', 'TURKIYE': 'TR',
      'SWITZERLAND': 'CH', 'SWEDEN': 'SE', 'FINLAND': 'FI', 'NORWAY': 'NO',
      'ITALY': 'IT', 'SPAIN': 'ES', 'AUSTRALIA': 'AU', 'RUSSIA': 'RU',
      'POLAND': 'PL', 'UAE': 'AE', 'HONG KONG': 'HK', 'INDIA': 'IN',
      'BRAZIL': 'BR', 'KOREA': 'KR',
    };
    for (final entry in aliases.entries) {
      if (normalized.contains(entry.key)) return entry.value;
    }
    return null;
  }

  String _flagEmoji(String? countryCode) {
    if (countryCode == null || countryCode.length != 2) return '🌐';
    return String.fromCharCodes(countryCode.toUpperCase().codeUnits
        .map((unit) => 0x1F1E6 + unit - 0x41));
  }
  String tr(String en, String fa) => persian ? fa : en;

  void showPlusVpnMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      backgroundColor: const Color(0xFFED1844),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      duration: const Duration(seconds: 3),
    ));
  }

  Future<void> _renameProfile() async {
    if (!hasProfile) return;
    final controller = TextEditingController(text: selectedProfile);
    final renamed = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Rename profile', 'تغییر نام پروفایل')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Profile name', 'نام پروفایل')),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    final value = renamed?.trim();
    if (value != null && value.isNotEmpty && mounted) {
      setState(() => selectedProfile = value);
      await _persistProfile();
      showPlusVpnMessage(tr('Profile name updated', 'نام پروفایل تغییر کرد'));
    }
    controller.dispose();
  }

  bool _isSupportedShareLink(String line) => RegExp(
    r'^(vless|vmess|trojan|ss|ssr|hysteria2|hy2|tuic|wireguard|wg|socks4|socks5h|socks5|socks|https?)://',
    caseSensitive: false,
  ).hasMatch(line.trim());

  String? _normalizeShareLinkSubscription(String content) {
    List<String> cleanLines(String value) => value
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty &&
            !line.startsWith('#') &&
            !line.toLowerCase().startsWith('subscription-userinfo:'))
        .toList();

    bool isLinkList(String value) {
      final lines = cleanLines(value);
      return lines.isNotEmpty && lines.every(_isSupportedShareLink);
    }

    String? decode(String value) {
      try {
        final compact = value.replaceAll(RegExp(r'\s+'), '');
        final normalized = compact.replaceAll('-', '+').replaceAll('_', '/');
        final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
        return utf8.decode(base64.decode(padded), allowMalformed: false).trim();
      } catch (_) {
        return null;
      }
    }

    final trimmed = content.trim();
    if (isLinkList(trimmed)) return cleanLines(trimmed).join('\n');

    final decoded = decode(trimmed);
    if (decoded != null && isLinkList(decoded)) return cleanLines(decoded).join('\n');

    final decodedLines = <String>[];
    for (final line in cleanLines(trimmed)) {
      if (_isSupportedShareLink(line)) {
        decodedLines.add(line);
        continue;
      }
      final decodedLine = decode(line);
      if (decodedLine == null || !_isSupportedShareLink(decodedLine)) return null;
      decodedLines.add(decodedLine);
    }
    return decodedLines.isEmpty ? null : decodedLines.join('\n');
  }

  String _detectProfileFormat(String content, {String? extension}) {
    final trimmed = content.trimLeft();
    if (trimmed.startsWith('[Interface]')) return 'conf';
    if (_normalizeShareLinkSubscription(content) != null) return 'links';
    if (extension?.toLowerCase() == 'json' || trimmed.startsWith('{') || trimmed.startsWith('[')) return 'json';
    if (extension?.toLowerCase() == 'txt') return 'links';
    return 'yaml';
  }

  bool _validateProfile(String content, String format) {
    if (format == 'links' || _normalizeShareLinkSubscription(content) != null) {
      return _normalizeShareLinkSubscription(content) != null;
    }
    if (format == 'conf') {
      final hasInterface = RegExp(
        r'^\s*\[Interface\]\s*$',
        multiLine: true,
      ).hasMatch(content);
      final hasPeer = RegExp(
        r'^\s*\[Peer\]\s*$',
        multiLine: true,
      ).hasMatch(content);
      final hasPrivateKey = RegExp(
        r'^\s*PrivateKey\s*=\s*\S+',
        multiLine: true,
      ).hasMatch(content);
      return hasInterface && hasPeer && hasPrivateKey;
    }
    try {
      final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML, JSON or WireGuard .conf profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML، JSON یا WireGuard conf وارد کنید'));
      return;
    }
    final controller = TextEditingController(text: _profileContent);
    final edited = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Edit profile', 'ویرایش پروفایل')),
        content: SizedBox(
          width: 560,
          child: TextField(
            controller: controller,
            autofocus: true,
            minLines: 10,
            maxLines: 18,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: tr('Paste profile content', 'محتوای پروفایل را وارد کنید'),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    controller.dispose();
    if (edited == null || !mounted) return;
    if (!_validateProfile(edited, _profileFormat)) {
      showPlusVpnMessage(tr('Invalid profile syntax; changes were not saved', 'ساختار پروفایل معتبر نیست؛ تغییرات ذخیره نشد'));
      return;
    }
    final previousContent = _profileContent;
    setState(() {
      _profileContent = edited;
      _refreshConfigurations(edited, _profileFormat);
    });
    await _persistProfile(previousContent: previousContent);
    showPlusVpnMessage(tr('Profile content updated', 'محتوای پروفایل به‌روزرسانی شد'));
  }

  Future<void> _deleteProfile() async {
    if (!hasProfile) return;
    if (connected) {
      showPlusVpnMessage(tr('Disconnect before removing the active profile', 'برای حذف پروفایل فعال ابتدا اتصال را قطع کنید'));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Delete profile?', 'حذف پروفایل؟')),
        content: Text(tr('This removes the profile from the current app view.', 'این کار پروفایل را از فهرست فعلی برنامه حذف می‌کند.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tr('Cancel', 'انصراف'))),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr('Delete', 'حذف'), style: const TextStyle(color: Color(0xFFED1844))),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      _savedProfiles.removeWhere((p) => p['content'] == _profileContent);
      final next = _savedProfiles.isNotEmpty ? _savedProfiles.first : null;
      setState(() {
        hasProfile = next != null;
        selectedProfile = next?['name'] ?? tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileFormat = next?['format'] ?? 'yaml';
        _profileContent = next?['content'];
        _configurations = [];
        _selectedConfigurationIndex = 0;
        if (next != null && _profileContent != null) {
          hasProfile = _validateProfile(_profileContent!, _profileFormat);
          if (hasProfile) _refreshConfigurations(_profileContent!, _profileFormat);
        }
      });
      await _persistProfile();
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
      if (_profileFormat == 'conf') return null;
      final dynamic decoded = _profileFormat == 'json' ? jsonDecode(content) : loadYaml(content);
      if (decoded is! Map) return null;
      for (final entry in decoded.entries) {
        final key = entry.key.toString().toLowerCase().replaceAll('-', '_');
        if (key == 'subscription' || key == 'subscription_url' || key == 'subscriptionurl') {
          final value = entry.value;
          if (value is String) {
            final uri = Uri.tryParse(value.trim());
            if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty) {
              return uri.toString();
            }
          }
        }
      }
    } catch (_) {
      // Invalid content is rejected during import/edit validation.
    }
    return null;
  }

  Future<void> _copySubscriptionLink() async {
    final link = _profileFormat == 'links'
        ? _normalizeShareLinkSubscription(_profileContent ?? '')
        : _subscriptionLink();
    if (link == null) {
      showPlusVpnMessage(tr(
        'No subscription URL or share-link list was found in this profile',
        'آدرس اشتراک یا فهرست لینک سرورها در این پروفایل پیدا نشد',
      ));
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) {
      showPlusVpnMessage(tr('Subscription link copied', 'لینک اشتراک کپی شد'));
    }
  }

  Future<void> _exportProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a profile before exporting', 'برای خروجی گرفتن ابتدا پروفایل وارد کنید'));
      return;
    }
    final extension = _profileFormat == 'json'
        ? 'json'
        : _profileFormat == 'conf' ? 'conf' : (_profileFormat == 'links' || _profileFormat == 'subscription') ? 'txt' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || !hasProfile) {
      fileName = 'plusvpn-profile.$extension';
    } else if (!fileName.toLowerCase().endsWith('.$extension')) {
      fileName = '$fileName.$extension';
    }
    try {
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export profile', 'ذخیره فایل پروفایل'),
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [extension],
        bytes: Uint8List.fromList(utf8.encode(_profileContent!)),
      );
      if (!mounted) return;
      if (savedPath == null) return;
      showPlusVpnMessage(tr('Profile exported successfully', 'فایل پروفایل با موفقیت خروجی گرفته شد'));
    } catch (error) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not export profile', 'خروجی گرفتن از پروفایل ممکن نشد'));
    }
  }

  Future<void> _testConfigurationPing(int index, {required bool tcp}) async {
    if (index < 0 || index >= _configurations.length || !hasProfile || _profileContent == null) return;
    final config = _configurations[index];
    setState(() => config['ping'] = tr('Testing…', 'در حال تست…'));
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (index >= _runtimeServerConfigs.length) {
        throw const FormatException('The selected proxy could not be resolved by sing-box.');
      }
      final result = await SingBox.instance.ping(
        _runtimeServerConfigs[index],
        method: tcp ? SingBoxPingMethod.tcp : SingBoxPingMethod.proxyHead,
        timeout: const Duration(seconds: 12),
      );
      if (!mounted) return;
      if (result.success) {
        setState(() => config['ping'] = '${result.ping} ms');
        showPlusVpnMessage(tr(
          "${tcp ? 'TCP' : 'Proxy'} ping: ${result.ping} ms",
          "پینگ ${tcp ? 'TCP' : 'پروکسی'}: ${result.ping} میلی‌ثانیه",
        ));
      } else {
        setState(() => config['ping'] = tr('Failed', 'ناموفق'));
        showPlusVpnMessage(result.errorMessage ?? tr('Ping test failed', 'تست پینگ ناموفق بود'));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Failed', 'ناموفق'));
      showPlusVpnMessage(tr('Ping test failed: $error', 'تست پینگ ناموفق بود: $error'));
    }
  }

  Future<void> _testConfigurationTcpPing(int index) =>
      _testConfigurationPing(index, tcp: true);

  Future<void> _testConfigurationProxyPing(int index) =>
      _testConfigurationPing(index, tcp: false);

  Future<void> _selectConfiguration(int index) async {
    if (index < 0 || index >= _configurations.length) return;
    if (!connected) {
      setState(() => _selectedConfigurationIndex = index);
      return;
    }
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (index >= _runtimeServerConfigs.length) {
        throw const FormatException('Selected server is not available in the active profile.');
      }
      final server = _runtimeServerConfigs[index];
      final group = _liveGroups.where((candidate) =>
          candidate.items.any((item) => item.tag == server.name)).firstOrNull;
      if (group == null) {
        throw StateError('The selected server is not present in the active sing-box selector group.');
      }
      await SingBox.instance.selectOutbound(group.tag, server.name);
      await SingBox.instance.setActiveServerConfig(server.id);
      if (mounted) setState(() {
        _selectedConfigurationIndex = index;
        _activeConfigurationIndex = index;
      });
      _recordLog('INFO', 'Selected proxy server ${server.name}');
      if (mounted) showPlusVpnMessage(tr('Server switched: ${server.name}', 'سرور تغییر کرد: ${server.name}'));
    } catch (error) {
      _recordLog('ERROR', 'Server selection failed: $error');
      if (mounted) showPlusVpnMessage(tr('Could not switch server: $error', 'تغییر سرور ممکن نشد: $error'));
    }
  }

  Future<SingBoxServerConfig> _getServerConfigAt(int index) async {
    if (_runtimeServerConfigs.length != _configurations.length) {
      _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
    }
    if (index < 0 || index >= _runtimeServerConfigs.length) {
      throw const FormatException('Could not resolve the selected server profile.');
    }
    return _runtimeServerConfigs[index];
  }

  String _shareTextForServer(SingBoxServerConfig server) {
    if (server.link != null && server.link!.isNotEmpty) return server.link!;
    if (server.outbound != null) {
      try {
        return SingBoxShareLink.toLink(server.outbound!);
      } catch (_) {}
    }
    return server.config;
  }

  Future<void> _showQrCode(String data, String title) async {
    if (data.length > 2400) {
      showPlusVpnMessage(tr(
        'This content is too large for a reliable QR code. Use Share or Export instead.',
        'محتوا برای QR مطمئن بیش از حد بزرگ است؛ از اشتراک‌گذاری یا خروجی فایل استفاده کنید.',
      ));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 280,
          height: 300,
          child: Column(children: [
            Expanded(child: QrImageView(
              data: data,
              version: QrVersions.auto,
              size: 260,
              backgroundColor: Colors.white,
              errorCorrectionLevel: QrErrorCorrectLevel.M,
            )),
            Text(tr('Scan to import this configuration', 'برای واردکردن این کانفیگ اسکن کنید'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
      ),
    );
  }

  Future<void> _shareProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a profile before sharing', 'برای اشتراک‌گذاری ابتدا پروفایل وارد کنید'));
      return;
    }
    try {
      await Share.share(_profileContent!, subject: selectedProfile);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not open the share sheet: $error', 'بازکردن منوی اشتراک‌گذاری ممکن نشد: $error'));
    }
  }

  Future<void> _showProfileQr() async {
    if (!hasProfile || _profileContent == null) return;
    await _showQrCode(_profileContent!, selectedProfile);
  }

  Future<void> _shareConfiguration(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await Share.share(_shareTextForServer(server), subject: server.name);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not share this configuration: $error', 'اشتراک‌گذاری این کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _showConfigurationQr(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await _showQrCode(_shareTextForServer(server), server.name);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not create QR code: $error', 'ساخت QR ممکن نشد: $error'));
    }
  }

  Future<void> _copyConfigurationLink(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await Clipboard.setData(ClipboardData(text: _shareTextForServer(server)));
      if (mounted) showPlusVpnMessage(tr('Configuration copied to clipboard', 'کانفیگ در کلیپ‌بورد کپی شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not copy configuration: $error', 'کپی کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _exportConfiguration(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      final text = _shareTextForServer(server);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export configuration', 'خروجی کانفیگ'),
        fileName: '${server.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')}.txt',
        type: FileType.custom,
        allowedExtensions: ['txt'],
        bytes: Uint8List.fromList(utf8.encode(text)),
      );
      if (path != null && mounted) showPlusVpnMessage(tr('Configuration exported', 'کانفیگ خروجی گرفته شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not export configuration: $error', 'خروجی کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _handleConfigurationAction(int index, int action) async {
    if (index < 0 || index >= _configurations.length) return;
    setState(() => _selectedConfigurationIndex = index);
    final currentName = _configurations[index]['name'] ?? 'Config ${index + 1}';
    switch (action) {
      case 4:
        final controller = TextEditingController(text: currentName);
        final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
          title: Text(tr('Rename configuration', 'تغییر نام کانفیگ')),
          content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(labelText: tr('Configuration name', 'نام کانفیگ'))),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(tr('Save', 'ذخیره')))],
        ));
        controller.dispose();
        if (value != null && value.trim().isNotEmpty && mounted) {
          setState(() => _configurations[index]['name'] = value.trim());
          showPlusVpnMessage(tr('Configuration renamed', 'نام کانفیگ تغییر کرد'));
        }
        return;
      case 9:
        final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text(tr('Delete configuration?', 'حذف کانفیگ؟')),
          content: Text(tr('Remove this configuration from the current list?', 'این کانفیگ از فهرست فعلی حذف شود؟')),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'انصراف'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Delete', 'حذف'), style: const TextStyle(color: Color(0xFFED1844))))],
        ));
        if (confirmed == true && mounted) {
          setState(() {
            _configurations.removeAt(index);
            if (_configurations.isEmpty) _selectedConfigurationIndex = 0;
            else if (_selectedConfigurationIndex >= _configurations.length) _selectedConfigurationIndex = _configurations.length - 1;
          });
          showPlusVpnMessage(tr('Configuration removed from the current list', 'کانفیگ از فهرست فعلی حذف شد'));
        }
        return;
      case 7:
        await _testConfigurationTcpPing(index);
        return;
      case 8:
        await _testConfigurationProxyPing(index);
        return;
      case 3:
        showPlusVpnMessage(tr('Per-config editing needs a config-specific parser/editor', 'ویرایش مستقل کانفیگ به ویرایشگر اختصاصی نیاز دارد'));
        return;
      case 0:
        await _shareConfiguration(index);
        return;
      case 1:
        await _showConfigurationQr(index);
        return;
      case 2:
        await _copyConfigurationLink(index);
        return;
      case 5:
        showPlusVpnMessage(tr('Create a proxy group in the imported profile to group this server.', 'برای گروه‌بندی این سرور، گروه پروکسی را در پروفایل واردشده تعریف کنید.'));
        return;
      case 6:
        await _exportConfiguration(index);
        return;
    }
  }

  Future<void> _moveProfileToGroup(Map<String, String> profile) async {
    final controller = TextEditingController(text: profile['group'] ?? '');
    final group = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Move to Group', 'انتقال به گروه')),
        content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(labelText: tr('Group name', 'نام گروه'), hintText: tr('e.g. Work, Travel, Favorites', 'مثلاً کاری، سفر، موردعلاقه'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    controller.dispose();
    if (group == null || group.isEmpty) return;
    profile['group'] = group;
    await _secureStore.write(key: _profilesSecretKey, value: jsonEncode(_savedProfiles));
    if (mounted) {
      setState(() {});
      showPlusVpnMessage(tr('Profile moved to $group', 'پروفایل به گروه $group منتقل شد'));
    }
  }

  Future<void> _handleProfileAction(int action) async {
    switch (action) {
      case 0:
        await _shareProfile();
        return;
      case 1:
        await _showProfileQr();
        return;
      case 2:
        _copySubscriptionLink();
        return;
      case 5:
        final profile = _savedProfiles.where((p) => p['content'] == _profileContent).firstOrNull;
        if (profile != null) await _moveProfileToGroup(profile);
        return;
      case 6:
        _exportProfile();
        return;
      case 3:
        _editProfile();
        return;
      case 4:
        _renameProfile();
        return;
      case 9:
        _deleteProfile();
        return;
      case 7:
        if (_configurations.isEmpty) {
          showPlusVpnMessage(tr('No proxy is available to test', 'پروکسی‌ای برای آزمایش وجود ندارد'));
        } else {
          await _testConfigurationTcpPing(_selectedConfigurationIndex);
        }
        return;
      case 8:
        if (_configurations.isEmpty) {
          showPlusVpnMessage(tr('No proxy is available to test', 'پروکسی‌ای برای آزمایش وجود ندارد'));
        } else {
          await _testConfigurationProxyPing(_selectedConfigurationIndex);
        }
        return;
      default:
        showPlusVpnMessage(tr('This action is not available for the current profile', 'این عملیات برای پروفایل فعلی در دسترس نیست'));
    }
  }

  Widget profileMenu() => PopupMenuButton<int>(
    tooltip: tr('Profile actions', 'عملیات پروفایل'),
    constraints: const BoxConstraints(minWidth: 0, maxWidth: 230),
    onSelected: _handleProfileAction,
    itemBuilder: (context) => [
      _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
      _profileMenuItem(1, Icons.qr_code, 'اشتراک‌گذاری از طریق QR', 'Share via QR'),
      _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
      _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
      _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
      _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to Group'),
      _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
      _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
      _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
      const PopupMenuItem<int>(
        enabled: false,
        height: 1,
        padding: EdgeInsets.zero,
        child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844)),
      ),
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert, size: 26),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) {
    // Keep ordinary actions compact on one line; only the subscription-link
    // action gets extra height when its localized label needs a second line.
    final label = tr(en, fa);
    final wraps = value == 2;
    return PopupMenuItem<int>(
      value: value,
      height: wraps ? 48 : 38,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 0),
      child: SizedBox(
        width: 190,
        child: Row(
          textDirection: TextDirection.rtl,
          children: [
            Icon(icon, size: 18, color: destructive ? const Color(0xFFED1844) : null),
            const SizedBox(width: 7),
            Expanded(child: Text(
              label,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.right,
              maxLines: wraps ? 2 : 1,
              softWrap: wraps,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.08,
                color: destructive ? const Color(0xFFED1844) : null,
                fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
              ),
            )),
          ],
        ),
      ),
    );
  }

  Future<void> _importProfileContent(String content, String format, String name) async {
    if (!_validateProfile(content, format)) {
      if (mounted) showPlusVpnMessage(tr('Invalid profile structure or WireGuard .conf file', 'ساختار پروفایل یا فایل WireGuard conf معتبر نیست'));
      return;
    }
    if (!mounted) return;
    // Re-importing identical content selects the existing saved profile.
    // Different content always gets its own record, even when filenames or
    // subscription names are identical.
    final normalizedLinks = _normalizeShareLinkSubscription(content);
    if (normalizedLinks != null) {
      format = normalizedLinks.split('\\n').length > 1 ? 'subscription' : 'links';
    }
    final existing = _savedProfiles.where((p) => p['content'] == content).firstOrNull;
    final baseName = name.trim().isEmpty ? tr('Imported profile', 'پروفایل واردشده') : name.trim();
    var uniqueName = existing?['name'] ?? baseName;
    if (existing == null) {
      var suffix = 2;
      while (_savedProfiles.any((p) => p['name'] == uniqueName)) {
        uniqueName = '$baseName ($suffix)';
        suffix++;
      }
    }
    _runtimeServerConfigs = [];
    setState(() {
      selectedProfile = uniqueName;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    await _persistProfile();
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  Future<void> _importProfileFromUrl() async {
    final urlController = TextEditingController();
    final nameController = TextEditingController();
    final input = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Import profile from URL', 'وارد کردن پروفایل از لینک')),
        content: SizedBox(width: 520, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: urlController, autofocus: true, keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: tr('Subscription or profile URL', 'لینک اشتراک یا پروفایل'), hintText: 'https://example.com/profile.yaml')),
          const SizedBox(height: 10),
          TextField(controller: nameController,
            decoration: InputDecoration(labelText: tr('Profile name (optional)', 'نام پروفایل (اختیاری)'))),
          const SizedBox(height: 8),
          Text(tr('Supports YAML, JSON, WireGuard .conf and sing-box proxy-link subscriptions.', 'لینک مستقیم متن YAML، JSON یا WireGuard conf پشتیبانی می‌شود. اشتراک‌های لینک پروکسی مثل VLESS/VMess به موتور سازگار نیاز دارند.'),
            style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, {'url': urlController.text.trim(), 'name': nameController.text.trim()}),
            child: Text(tr('Download & import', 'دریافت و وارد کردن'))),
        ],
      ),
    );
    urlController.dispose();
    nameController.dispose();
    if (input == null || input['url']!.isEmpty || !mounted) return;
    final uri = Uri.tryParse(input['url']!);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.isEmpty) {
      showPlusVpnMessage(tr('Enter a valid HTTP or HTTPS URL', 'لینک HTTP یا HTTPS معتبر وارد کنید'));
      return;
    }
    showPlusVpnMessage(tr('Downloading profile…', 'در حال دریافت پروفایل…'));
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.userAgentHeader, 'PlusVPN/1.0');
      final response = await request.close().timeout(const Duration(seconds: 25));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = await response.fold<List<int>>([], (all, chunk) {
        all.addAll(chunk);
        if (all.length > 5 * 1024 * 1024) throw const FormatException('Profile exceeds 5 MB');
        return all;
      }).timeout(const Duration(seconds: 30));
      var content = utf8.decode(bytes, allowMalformed: false).trim();
      var format = _detectProfileFormat(content, extension: uri.pathSegments.isEmpty
          ? null : uri.pathSegments.last.split('.').last);
      if (!_validateProfile(content, format)) {
        try {
          final decodedBytes = base64.decode(content.replaceAll(RegExp(r'\s+'), ''));
          final decodedContent = utf8.decode(decodedBytes).trim();
          final decodedFormat = decodedContent.startsWith('[Interface]') ? 'conf'
              : decodedContent.startsWith('{') ? 'json' : 'yaml';
          if (_validateProfile(decodedContent, decodedFormat)) {
            content = decodedContent;
            format = decodedFormat;
          }
        } catch (_) {}
      }
      if (!_validateProfile(content, format)) {
        throw const FormatException('Downloaded content is not a supported profile');
      }
      final profileName = input['name']!.isNotEmpty ? input['name']!
          : (uri.pathSegments.isNotEmpty && uri.pathSegments.last.isNotEmpty
              ? uri.pathSegments.last : tr('Downloaded profile', 'پروفایل دریافت‌شده'));
      await _importProfileContent(content, format, profileName);
    } catch (error) {
      _recordLog('ERROR', 'URL profile import failed: $error');
      if (mounted) showPlusVpnMessage(tr('Download failed or URL content is not a supported YAML, JSON or WireGuard profile', 'دریافت ناموفق بود یا محتوای لینک پروفایل YAML، JSON یا WireGuard معتبر نیست'));
    } finally {
      client?.close(force: true);
    }
  }

  Future<void> importProfile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json', 'conf', 'txt'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (mounted) showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }
    final extension = (file.extension ?? '').toLowerCase();
    final format = _detectProfileFormat(utf8.decode(bytes, allowMalformed: true), extension: extension);
    try {
      await _importProfileContent(utf8.decode(bytes), format, file.name);
    } catch (_) {
      if (mounted) showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
    }
  }

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final content = data?.text?.trim();
    if (content == null || content.isEmpty) {
      if (mounted) showPlusVpnMessage(tr('Clipboard is empty', 'محتوای کلیپ‌بورد خالی است'));
      return;
    }
    final format = _detectProfileFormat(content);
    await _importProfileContent(content, format, tr('Clipboard profile', 'پروفایل کلیپ‌بورد'));
  }

  Future<void> _pasteProfileContent() async {
    final controller = TextEditingController();
    final content = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')),
        content: SizedBox(width: 520, child: TextField(
          controller: controller, minLines: 8, maxLines: 16, autofocus: true,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(hintText: tr('Paste YAML, JSON or WireGuard .conf here', 'محتوای YAML، JSON یا WireGuard conf را اینجا بچسبانید')),
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text(tr('Import', 'وارد کردن'))),
        ],
      ),
    );
    controller.dispose();
    if (content == null || content.trim().isEmpty) return;
    final text = content.trim();
    final format = _detectProfileFormat(text);
    await _importProfileContent(text, format, tr('Pasted profile', 'پروفایل چسبانده‌شده'));
  }

  Future<void> _showAddProfileOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Add profile', 'افزودن پروفایل'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          ListTile(leading: const Icon(Icons.folder_open, color: Color(0xFF526DDB)), title: Text(tr('Choose file from device', 'انتخاب فایل از گوشی')), subtitle: Text(tr('YAML, JSON, WireGuard or proxy-link subscriptions', 'YAML، JSON، WireGuard یا اشتراک لینک پروکسی')), onTap: () { Navigator.pop(ctx); importProfile(); }),
          ListTile(leading: const Icon(Icons.content_paste, color: Color(0xFF526DDB)), title: Text(tr('Import from clipboard', 'وارد کردن از کلیپ‌بورد')), subtitle: Text(tr('Copy a profile text, then import it', 'متن پروفایل را کپی و وارد کنید')), onTap: () { Navigator.pop(ctx); _importFromClipboard(); }),
          ListTile(leading: const Icon(Icons.link, color: Color(0xFF526DDB)), title: Text(tr('Import from URL', 'وارد کردن از لینک')), subtitle: Text(tr('Download profile or subscription file', 'دریافت فایل پروفایل یا اشتراک')), onTap: () { Navigator.pop(ctx); _importProfileFromUrl(); }),
          ListTile(leading: const Icon(Icons.edit_note, color: Color(0xFF526DDB)), title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')), subtitle: Text(tr('Paste YAML, JSON, WireGuard or proxy links manually', 'چسباندن دستی YAML، JSON، WireGuard یا لینک پروکسی')), onTap: () { Navigator.pop(ctx); _pasteProfileContent(); }),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(
      body: SafeArea(child: ListView(padding: EdgeInsets.all(_activeTab == 0 ? 13 : 18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, child: Text(persian ? 'English' : 'فارسی'))),
      dashboardPanel(SizedBox(height: 210, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          pill(
            tr(
              !_tunnelStateKnown ? 'Checking' : connected ? 'Connected' : 'Disconnected',
              !_tunnelStateKnown ? 'در حال بررسی' : connected ? 'متصل' : 'قطع',
            ),
            color: !_tunnelStateKnown
                ? const Color(0xFFE8A23A)
                : connected ? const Color(0xFF16A765) : const Color(0xFF8A94A6),
          ),
          const SizedBox(width: 8),
          pill(tr('Home','خانه')),
          const Spacer(),
          Text(tr('IP unavailable', 'آی‌پی در دسترس نیست'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.blueGrey)),
        ])),
        Positioned(left: 105, top: 88, child: Opacity(
          opacity: .43,
          child: CountryFlag(emoji: _flagEmoji(_selectedCountryCode), width: 190, height: 72),
        )),
        Positioned(left: 30, top: 96, child: IgnorePointer(child: AnimatedOpacity(
          opacity: connected ? 1 : 0,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut,
          child: const PlusVpnMark(size: 70),
        ))),
        Positioned(left: 30, top: 166, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Run time','زمان اجرا')), Text(_formatSessionDuration(_liveStats?.duration), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
        ])),
        Positioned(right: 8, top: 28, child: Column(children: [
          AnimatedBuilder(
            animation: _powerPulseController,
            builder: (context, _) {
              final pulseActive = _powerPulseController.isAnimating;
              final wave = pulseActive
                  ? math.sin(_powerPulseController.value * math.pi * 8)
                  : 0.0;
              final stateColor = const Color(0xFFED1945);
              final outer = stateColor.withOpacity(connected ? .20 : .16);
              final middle = stateColor.withOpacity(connected ? .30 : .25);
              final inner = stateColor.withOpacity(connected ? .43 : .36);
              return SizedBox(
                width: 124,
                height: 124,
                child: Stack(alignment: Alignment.center, children: [
                  // The broad halo gently expands/contracts; the smaller shaded rings
                  // follow at reduced amplitude to keep the pulse soft and layered.
                  Transform.scale(scale: 1.0 + wave * .055, child: Container(
                    width: 120, height: 120,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: outer),
                  )),
                  Transform.scale(scale: 1.0 + wave * .032, child: Container(
                    width: 104, height: 104,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: middle),
                  )),
                  Transform.scale(scale: 1.0 + wave * .018, child: Container(
                    width: 88, height: 88,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: inner),
                  )),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: (_tunnelRequestInProgress || !_tunnelStateKnown) ? null : () {
                        _powerPulseController.forward(from: 0);
                        _toggleTunnel();
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeInOut,
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFFED1945),
                          boxShadow: [BoxShadow(
                            color: stateColor.withOpacity(connected ? .34 : .24),
                            blurRadius: connected ? 24 : 17,
                            spreadRadius: connected ? 5 : 2,
                          )],
                        ),
                        child: _tunnelRequestInProgress
                            ? Icon(Icons.more_horiz, color: Colors.white, size: 34)
                            : SizedBox(
                                width: 42,
                                height: 42,
                                child: Stack(alignment: Alignment.center, children: [
                                  Container(width: 42, height: 12, color: Colors.white),
                                  Container(width: 12, height: 42, color: Colors.white),
                                ]),
                        ),
                      ),
                    ),
                  ),
                ]),
              );
            },
          ),
          const SizedBox(height: 3),
          Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      if (_savedProfiles.isNotEmpty) ...[
        const SizedBox(height: 7),
        dashboardPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.folder_copy_outlined, tr('Manual profiles & configs', 'پروفایل‌ها و کانفیگ‌های دستی'))),
            Text('${_savedProfiles.length}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 6),
          Text(tr('Tap a saved profile to load its complete server list below. Then tap a server row to select it; connect to activate, or tap while connected to switch if the engine supports it.', 'برای بارگذاری همه سرورهای هر پروفایل، روی آن بزنید. سپس ردیف سرور را انتخاب کنید؛ برای فعال‌سازی وصل شوید یا هنگام اتصال، در صورت پشتیبانی موتور، روی سرور بزنید تا تغییر کند.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          const SizedBox(height: 6),
          for (final profile in _savedProfiles)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () { if (profile['content'] != _profileContent) _switchSavedProfile(profile); },
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                decoration: BoxDecoration(color: profile['content'] == _profileContent ? const Color(0xFFE9ECFF) : const Color(0xFFF9FAFF), borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Icon(profile['content'] == _profileContent ? Icons.radio_button_checked : Icons.insert_drive_file_outlined, color: profile['content'] == _profileContent ? const Color(0xFF526DDB) : Colors.blueGrey, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(profile['name'] ?? tr('Manual profile', 'پروفایل دستی'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                  Text((profile['format'] ?? '').toUpperCase(), style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                  if (profile['content'] == _profileContent) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.check_circle, color: Color(0xFF16A765), size: 16)),
                ]),
              ),
            ),
          const SizedBox(height: 3),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () => setState(() => _activeTab = 2), icon: const Icon(Icons.manage_accounts_outlined, size: 16), label: Text(tr('Manage all profiles', 'مدیریت همه پروفایل‌ها'))),
        ])),
      ],
      if (_configurations.isNotEmpty) ...[
        const SizedBox(height: 7),
        dashboardPanel(ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 8),
          childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
          leading: const Icon(Icons.tune_rounded, color: Color(0xFFED1945)),
          title: Text(tr('Proxy controls', 'کنترل‌های پروکسی'), style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(
            '${_configurations.length} ${tr('servers', 'سرور')} • ${_dashboardConfigurationIndex >= 0 ? _configurations[_dashboardConfigurationIndex]['name']! : tr('No server selected', 'سروری انتخاب نشده')}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          children: [
            Wrap(spacing: 7, runSpacing: 7, children: [
              ChoiceChip(label: Text(tr('Rule', 'قوانین')), avatar: const Icon(Icons.alt_route, size: 16),
                selected: false, onSelected: connected ? (_) => _setClashMode('Rule') : null),
              ChoiceChip(label: Text(tr('Global', 'جهانی')), avatar: const Icon(Icons.public, size: 16),
                selected: false, onSelected: connected ? (_) => _setClashMode('Global') : null),
              ChoiceChip(label: Text(tr('Direct', 'مستقیم')), avatar: const Icon(Icons.arrow_outward, size: 16),
                selected: false, onSelected: connected ? (_) => _setClashMode('Direct') : null),
              ActionChip(avatar: const Icon(Icons.speed, size: 16), label: Text(tr('Test all delays', 'تست پینگ همه')),
                onPressed: _showMozillaTestInfo),
            ]),
            const SizedBox(height: 10),
            heading(Icons.hub_outlined, tr('Active proxy groups', 'گروه‌های فعال پروکسی')),
            const SizedBox(height: 6),
            if (!connected || _liveGroups.isEmpty)
              Text(tr('Live group selectors appear after the sing-box tunnel starts.', 'انتخاب گروه‌های زنده پس از اتصال موتور sing-box نمایش داده می‌شود.'),
                style: const TextStyle(fontSize: 11, color: Colors.blueGrey))
            else
              ..._liveGroups.map((group) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${group.tag} • ${group.type.toUpperCase()}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                  const SizedBox(height: 5),
                  Wrap(spacing: 6, runSpacing: 5, children: group.items.map((item) => ChoiceChip(
                    label: Text('${item.tag}${item.urlTestDelay == null ? '' : ' • ${item.urlTestDelay} ms'}'),
                    selected: group.selected == item.tag,
                    onSelected: group.selectable && connected ? (_) async {
                      try {
                        await SingBox.instance.selectOutbound(group.tag, item.tag);
                        _recordLog('INFO', 'Selected ${item.tag} in proxy group ${group.tag}');
                      } catch (error) {
                        _recordLog('ERROR', 'Proxy group selection failed: $error');
                        if (mounted) showPlusVpnMessage(error.toString());
                      }
                    } : null,
                  )).toList()),
                ]),
              )),
            const Divider(height: 18),
            Row(children: [
              Expanded(child: heading(Icons.dns_outlined, tr('All proxy servers', 'همه سرورهای پروکسی'))),
              Text('${_configurations.length}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 6),
            TextField(
              onChanged: (value) => setState(() => _proxySearch = value),
              decoration: InputDecoration(
                hintText: tr('Search by name or country', 'جست‌وجو بر اساس نام یا کشور'),
                prefixIcon: const Icon(Icons.search, color: Color(0xFF526DDB)),
                suffixIcon: _proxySearch.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => _proxySearch = '')),
                isDense: true, filled: true, fillColor: const Color(0xFFF3F5FF),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < _configurations.length; i++)
              if (_configurations[i]['name']!.toLowerCase().contains(_proxySearch.trim().toLowerCase()) ||
                  (_configurations[i]['country'] ?? '').toLowerCase().contains(_proxySearch.trim().toLowerCase()))
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _selectConfiguration(i),
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 1),
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    decoration: BoxDecoration(color: const Color(0xFFF9FAFF), borderRadius: BorderRadius.circular(8)),
                    child: Row(children: [
                      CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 25, height: 17),
                      const SizedBox(width: 4),
                      Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600))),
                      Container(padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(color: const Color(0x1FED1945), borderRadius: BorderRadius.circular(5)),
                        child: Text(_configurations[i]['ping'] ?? '— ms', maxLines: 1, softWrap: false,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFED1945)))),
                      const SizedBox(width: 4),
                      Icon(connected && i == _activeConfigurationIndex ? Icons.check_circle :
                        i == _selectedConfigurationIndex ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: connected && i == _activeConfigurationIndex ? const Color(0xFF16A765) :
                          i == _selectedConfigurationIndex ? const Color(0xFF526DDB) : Colors.blueGrey, size: 16),
                    ]),
                  ),
                ),
          ],
        )),
      ],

      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else if (_activeTab == 3) ...[
        _toolsTab(),
      ] else ...[
        _vpnHubTab(),
      ],
    ])),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 7),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(.07),
                  blurRadius: 14,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
              nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
              nav(Icons.work, tr('Tools','ابزارها'), 3),
              nav(Icons.hub_outlined, tr('VPN Hub','مرکز سرویس‌ها'), 4),
            ]),
          ),
        ),
      ),
    ),
  );

  Future<void> _openExternal(String url) async {
    final uri = Uri.parse(url);
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
        showPlusVpnMessage(tr('Could not open the link', 'باز کردن لینک ممکن نشد'));
      }
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not open link: $error', 'باز کردن لینک ناموفق بود: $error'));
    }
  }

  Widget _vpnHubTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.hub_outlined, tr('VPN Hub', 'مرکز موتورهای VPN'),
      tr('Multi-engine protocol hub · real capability status', 'مرکز چندموتوره پروتکل‌ها · وضعیت واقعی قابلیت‌ها')),
    const SizedBox(height: 16),
    _vpnHubEngineCatalog(),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.cloud_outlined, color: Color(0xFF526DDB), size: 27)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Cloudflare WARP', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text(tr('Service integration / sing-box profile', 'یکپارچه‌سازی سرویس / پروفایل sing-box'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
      ]),
      const SizedBox(height: 12),
      Text(tr('Native WARP account registration and a dedicated MASQUE engine are not implemented. WARP may run only when a valid compatible sing-box profile is imported and supported by the active core.', 'ثبت خودکار حساب WARP و موتور اختصاصی MASQUE پیاده‌سازی نشده است. WARP فقط در صورت واردکردن پروفایل معتبر و سازگار sing-box و پشتیبانی هسته قابل اجراست.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.file_upload_outlined),
          label: Text(tr('Import WARP config', 'وارد کردن کانفیگ WARP')))),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton.icon(onPressed: () => _openExternal('https://one.one.one.one/'),
          icon: const Icon(Icons.open_in_new), label: Text(tr('Official WARP', 'WARP رسمی')))),
      ]),
    ])),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFF9E3E7), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.shield_outlined, color: Color(0xFFED1844), size: 27)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Mozilla VPN', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text(tr('External official service · not a PlusVPN engine', 'سرویس رسمی خارجی · موتور داخلی PlusVPN نیست'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
      ]),
      const SizedBox(height: 12),
      Text(tr('Mozilla VPN requires its own account and app. Android allows one system VPN tunnel at a time; it cannot run simultaneously with PlusVPN’s sing-box tunnel. This entry is an external service shortcut, not an internal protocol adapter.', 'Mozilla VPN حساب و اپ رسمی خودش را می‌خواهد. اندروید هم‌زمان فقط یک تونل VPN سیستمی دارد و کنار sing-box PlusVPN اجرا نمی‌شود. این مورد میانبر سرویس خارجی است، نه آداپتور پروتکل داخلی.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, child: FilledButton.icon(
        onPressed: () => _openExternal('https://play.google.com/store/apps/details?id=org.mozilla.firefox.vpn'),
        icon: const Icon(Icons.shop_outlined), label: Text(tr('Get Mozilla VPN', 'دریافت Mozilla VPN')))),
    ])),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(Icons.public, tr('Firefox VPN', 'Firefox VPN')),
      const SizedBox(height: 8),
      Text(tr('Firefox browser-level VPN/proxy functionality is distinct from Mozilla VPN device-wide service. No native Firefox browser tunnel control or full-device engine is currently integrated here.', 'قابلیت VPN/پروکسی در سطح مرورگر Firefox با سرویس تمام‌دستگاهی Mozilla VPN متفاوت است. کنترل تونل مرورگر یا موتور تمام‌دستگاهی Firefox در این برنامه یکپارچه نشده است.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 10),
      OutlinedButton.icon(onPressed: () => _openExternal('https://www.mozilla.org/firefox/'),
        icon: const Icon(Icons.open_in_new), label: Text(tr('Firefox official site', 'وب‌سایت رسمی Firefox'))),
    ])),
    const SizedBox(height: 10),
    Text(tr('Protocol recognition, valid configuration, engine availability, and a real connected tunnel are separate states. Hub never marks an adapter-required protocol as connected.', 'شناسایی پروتکل، کانفیگ معتبر، آماده‌بودن موتور و تونل واقعاً متصل چهار وضعیت جدا هستند. Hub پروتکل نیازمند آداپتور را متصل نمایش نمی‌دهد.'),
      style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
  ]);

  Widget _vpnHubEngineCatalog() {
    final catalog = <({String name, String detail, bool ready, String protocol})>[
      (name: 'sing-box', detail: tr('Integrated engine · JSON/YAML profiles', 'موتور یکپارچه · پروفایل JSON/YAML'), ready: true, protocol: 'sing-box'),
      (name: 'WireGuard', detail: tr('Recognized · native adapter/config bridge required', 'شناسایی می‌شود · آداپتور بومی/تبدیل کانفیگ لازم است'), ready: false, protocol: 'WireGuard'),
      (name: 'VMess / VLESS / Trojan / Shadowsocks', detail: tr('URI recognized · conversion and adapter validation required', 'URI شناسایی می‌شود · تبدیل و اعتبارسنجی آداپتور لازم است'), ready: false, protocol: 'Proxy URI'),
      (name: 'ShadowsocksR (SSR)', detail: tr('Import recognized · dedicated engine required', 'ورود شناسایی می‌شود · موتور اختصاصی لازم است'), ready: false, protocol: 'SSR'),
      (name: 'SSTP', detail: tr('Protocol recognized · native engine not integrated', 'پروتکل شناسایی می‌شود · موتور بومی یکپارچه نیست'), ready: false, protocol: 'SSTP'),
      (name: 'SoftEther VPN', detail: tr('Protocol recognized · native engine not integrated', 'پروتکل شناسایی می‌شود · موتور بومی یکپارچه نیست'), ready: false, protocol: 'SoftEther'),
      (name: 'L2TP / IPsec', detail: tr('Protocol recognized · Android engine/platform validation required', 'پروتکل شناسایی می‌شود · موتور و محدودیت‌های Android نیازمند بررسی است'), ready: false, protocol: 'L2TP/IPsec'),
      (name: 'Hysteria / Hysteria 2 / TUIC', detail: tr('URI recognized · core-version and conversion validation required', 'URI شناسایی می‌شود · نسخه هسته و تبدیل نیازمند اعتبارسنجی است'), ready: false, protocol: 'Modern proxy'),
    ];
    return panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(Icons.memory_outlined, tr('Engine registry & execution readiness', 'رجیستری موتور و آمادگی اجرا')),
      const SizedBox(height: 10),
      for (final engine in catalog) Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(engine.ready ? Icons.check_circle : Icons.build_circle_outlined, color: engine.ready ? const Color(0xFF16A765) : const Color(0xFFB7791F), size: 20),
          const SizedBox(width: 9),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(engine.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            Text(engine.detail, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          ])),
          Text(engine.ready ? tr('Integrated', 'یکپارچه') : tr('Adapter needed', 'آداپتور لازم'), style: TextStyle(fontSize: 10, color: engine.ready ? const Color(0xFF16A765) : const Color(0xFFB7791F))),
        ]),
      ),
      const Divider(height: 18),
      Text(tr('Import a profile to inspect/manage it. This catalog is a capability declaration, not a claim that every listed protocol has a working tunnel implementation.', 'برای بررسی و مدیریت، پروفایل وارد کنید. این فهرست وضعیت قابلیت‌ها را اعلام می‌کند و ادعای وجود تونل اجرایی برای همه پروتکل‌ها نیست.'),
        style: const TextStyle(fontSize: 11, color: Colors.blueGrey, height: 1.4)),
      const SizedBox(height: 10),
      SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: _showAddProfileOptions,
        icon: const Icon(Icons.file_upload_outlined), label: Text(tr('Import / inspect profile', 'وارد کردن و بررسی پروفایل')))),
    ]));
  }

  Widget _sectionHeader(IconData icon, String title, String subtitle) =>
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 44, height: 44,
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(14)),
        child: Icon(icon, color: Theme.of(context).colorScheme.primary)),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text(subtitle, style: const TextStyle(color: Colors.blueGrey, fontSize: 13)),
      ])),
    ]);

  Widget _emptyState(IconData icon, String title, String subtitle, {Widget? action}) =>
    panel(SizedBox(width: double.infinity, child: Column(children: [
      const SizedBox(height: 18),
      Container(width: 76, height: 76,
        decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
        child: Icon(icon, size: 36, color: const Color(0xFF526DDB))),
      const SizedBox(height: 14),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Colors.blueGrey)),
      if (action != null) ...[const SizedBox(height: 16), action],
      const SizedBox(height: 10),
    ])));

  Future<void> _showMozillaTestInfo() async {
    if (!hasProfile || _profileContent == null || _configurations.isEmpty) {
      showPlusVpnMessage(tr('Import a profile with proxy servers first', 'ابتدا پروفایلی شامل سرورهای پروکسی وارد کنید'));
      return;
    }
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (_runtimeServerConfigs.isEmpty) throw const FormatException('No supported proxy servers were imported.');
      if (mounted) setState(() {
        for (final config in _configurations) { config['ping'] = tr('Testing…', 'در حال تست…'); }
      });
      var tested = 0;
      await for (final result in SingBox.instance.pingServers(
        _runtimeServerConfigs,
        concurrency: 4,
        timeout: const Duration(seconds: 8),
      )) {
        final index = _runtimeServerConfigs.indexWhere((server) => server.id == result.serverId);
        if (index >= 0 && index < _configurations.length && mounted) {
          setState(() => _configurations[index]['ping'] =
              result.success ? '${result.ping} ms' : tr('Failed', 'ناموفق'));
          tested++;
        }
      }
      if (mounted) showPlusVpnMessage(tr('Tested $tested proxy servers', '$tested سرور پروکسی آزمایش شد'));
    } catch (error) {
      _recordLog('ERROR', 'Proxy latency test failed: $error');
      if (mounted) showPlusVpnMessage(tr('Proxy test failed: $error', 'آزمایش پروکسی ناموفق بود: $error'));
    }
  }

  Future<void> _showMozillaLocations() async {
    if (_configurations.isEmpty) {
      showPlusVpnMessage(tr('Import a profile to see its servers', 'برای مشاهده سرورها ابتدا پروفایل وارد کنید'));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFFFF9F7),
      builder: (ctx) => SafeArea(child: SizedBox(
        height: MediaQuery.of(ctx).size.height * .72,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(18), child: Row(children: [
            Expanded(child: Text(tr('Imported proxy servers', 'سرورهای پروکسی واردشده'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
          ])),
          Expanded(child: ListView.separated(
            itemCount: _configurations.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, index) {
              final config = _configurations[index];
              return ListTile(
                leading: CountryFlag(emoji: _flagEmoji(config['country']), width: 42, height: 28),
                title: Text(config['name'] ?? "Server ${index + 1}"),
                subtitle: Text([
                  if (config['host'] != null) config['host']!,
                  if (config['port'] != null) ":${config['port']}",
                  config['ping'] ?? '— ms',
                ].join(' ')),
                trailing: index == _selectedConfigurationIndex
                    ? const Icon(Icons.check_circle, color: Color(0xFFED1844)) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _selectConfiguration(index);
                },
              );
            },
          )),
        ]),
      )),
    );
  }

  Widget _proxiesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.language, tr('Proxies', 'پروکسی‌ها'),
      tr('Your imported proxy endpoints', 'فهرست اتصال‌های پروکسی واردشده')),
    const SizedBox(height: 18),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFF9E3E7), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.public, color: Color(0xFFED1844), size: 26)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Imported proxy servers', 'سرورهای پروکسی واردشده'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          Text(tr('Your profile endpoints and server details', 'سرورها و جزئیات پروفایل واردشده'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
        Text(_flagEmoji(_selectedCountryCode), style: const TextStyle(fontSize: 27)),
      ]),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton.icon(onPressed: _showMozillaLocations, icon: const Icon(Icons.flag_outlined), label: Text(tr('Servers & details', 'سرورها و جزئیات')))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(onPressed: () => _showMozillaTestInfo(), icon: const Icon(Icons.network_ping), label: Text(tr('Test all servers', 'تست همه سرورها')))),
      ]),
      const SizedBox(height: 8),
      Text(tr('Server latency is measured by the sing-box engine. Select any imported server to make it active.', 'تأخیر سرورها با موتور sing-box سنجیده می‌شود. برای فعال‌کردن هر سرور آن را انتخاب کنید.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
    ])),
    const SizedBox(height: 16),
    panel(Row(children: [
      Expanded(child: _statTile(tr('Total proxies','تعداد پروکسی‌ها'), _configurations.length.toString(), Icons.dns_outlined)),
      const SizedBox(width: 10),
      Expanded(child: _statTile(tr('Selected','انتخاب‌شده'), _configurations.isEmpty ? '—' : (_selectedConfigurationIndex + 1).toString(), Icons.check_circle_outline)),
    ])),
    const SizedBox(height: 16),
    if (_configurations.isEmpty)
      _emptyState(Icons.public_off, tr('No proxies yet','هنوز پروکسی‌ای وجود ندارد'),
        tr('Import a YAML or JSON profile to see its proxy list here.', 'برای نمایش فهرست، یک پروفایل YAML یا JSON وارد کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.file_open),
          label: Text(tr('Import profile','وارد کردن پروفایل'))))
    else
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.dns_outlined, tr('Available configurations','کانفیگ‌های موجود')),
        const SizedBox(height: 8),
        TextField(
          onChanged: (value) => setState(() => _proxySearch = value),
          decoration: InputDecoration(
            hintText: tr('Search by name or country', 'جست‌وجو بر اساس نام یا کشور'),
            prefixIcon: const Icon(Icons.search, color: Color(0xFF526DDB)),
            suffixIcon: _proxySearch.isEmpty ? null : IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () => setState(() => _proxySearch = ''),
            ),
            filled: true,
            fillColor: const Color(0xFFF3F5FF),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          ),
        ),
        const SizedBox(height: 8),
        if (!_configurations.any((config) => config['name']!.toLowerCase().contains(_proxySearch.trim().toLowerCase()) || (config['country'] ?? '').toLowerCase().contains(_proxySearch.trim().toLowerCase())))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(child: Text(tr('No matching proxies', 'پروکسی مطابق جست‌وجو پیدا نشد'), style: const TextStyle(color: Colors.blueGrey))),
          ),
        Builder(builder: (context) {
          final query = _proxySearch.trim().toLowerCase();
          final visible = List<int>.generate(_configurations.length, (i) => i).where((i) =>
            _configurations[i]['name']!.toLowerCase().contains(query) ||
            (_configurations[i]['country'] ?? '').toLowerCase().contains(query)).toList();
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: visible.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: MediaQuery.sizeOf(context).width >= 600 ? 3 : 2,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: MediaQuery.sizeOf(context).width >= 600 ? 1.62 : 1.58,
            ),
            itemBuilder: (context, tile) {
              final i = visible[tile];
              final selected = i == _selectedConfigurationIndex;
              return InkWell(
                borderRadius: BorderRadius.circular(15),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFFF9E8EB) : const Color(0xFFF5E9EA),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: selected ? const Color(0xFFED1844) : const Color(0xFFDCC9CE)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                      if (selected) const Icon(Icons.check_circle, color: Color(0xFFED1844), size: 20),
                      PopupMenuButton<int>(
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 0, maxWidth: 224),
                        iconSize: 20, icon: const Icon(Icons.more_vert, color: Color(0xFF5B4147)),
                        onSelected: (action) => _handleConfigurationAction(i, action),
                        itemBuilder: (context) => [
                          _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
                          _profileMenuItem(1, Icons.qr_code, 'اشتراک با QR', 'Share via QR'),
                          _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
                          _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
                          _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
                          _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
                          const PopupMenuItem<int>(
                            enabled: false,
                            height: 1,
                            padding: EdgeInsets.zero,
                            child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844)),
                          ),
                        ],
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Text(_configurations[i]['country'] ?? tr('Country unknown', 'کشور نامشخص'),
                      style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
                    const Spacer(),
                    Row(children: [
                      Expanded(child: Text(tr('Ping', 'پینگ'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey))),
                      Text(_configurations[i]['ping'] ?? '— ms', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.blueGrey)),
                      IconButton(
                        tooltip: tr('Test ping', 'تست پینگ'),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                        icon: const Icon(Icons.bolt, color: Color(0xFFED1844), size: 20),
                        onPressed: () => _testConfigurationTcpPing(i),
                      ),
                    ]),
                  ]),
                ),
              );
            },
          );
        }),
      ])),
    const SizedBox(height: 16),
    panel(Row(children: [
      const Icon(Icons.info_outline, color: Colors.blueGrey),
      const SizedBox(width: 10),
      Expanded(child: Text(tr('Select a proxy before connecting, or switch servers instantly while the tunnel is running.',
        'پیش از اتصال سرور را انتخاب کنید؛ هنگام فعال‌بودن تونل نیز می‌توانید فوراً سرور را تغییر دهید.'),
        style: const TextStyle(fontSize: 12, color: Colors.blueGrey))),
    ])),
  ]);

  String _savedProfileFlag(Map<String, String> profile) {
    final content = profile['content'] ?? '';
    final format = profile['format'] ?? 'yaml';
    try {
      if (format == 'links' || format == 'subscription') {
        final links = _normalizeShareLinkSubscription(content);
        if (links != null) {
          for (final line in links.split('\n')) {
            final uri = Uri.tryParse(line.trim());
            final label = uri?.fragment.isNotEmpty == true ? Uri.decodeComponent(uri!.fragment) : (profile['name'] ?? '');
            final country = _countryFromConfigName(label);
            if (country != null) return _flagEmoji(country);
          }
        }
      } else if (format != 'conf') {
        final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
        final configs = _extractConfigurations(decoded);
        if (configs.isNotEmpty) {
          final country = configs.first['country'] ?? _countryFromConfigName(profile['name'] ?? '');
          return _flagEmoji(country);
        }
      }
    } catch (_) {}
    return _flagEmoji(_countryFromConfigName(profile['name'] ?? ''));
  }

  Future<void> _pingSavedProfile(Map<String, String> profile) async {
    final content = profile['content'];
    if (content == null || content.isEmpty || _savedProfilePingsInProgress.contains(content)) return;
    setState(() { _savedProfilePingsInProgress.add(content); _savedProfilePingResults[content] = tr('Testing…', 'در حال تست…'); });
    try {
      final servers = await SingBox.instance.importServerConfigs(content);
      if (servers.isEmpty) throw const FormatException('No supported proxy servers found.');
      var completed = 0;
      var online = 0;
      int? bestPing;
      await for (final result in SingBox.instance.pingServers(servers, concurrency: 4, timeout: const Duration(seconds: 8))) {
        completed++;
        if (result.success) {
          online++;
          if (bestPing == null || result.ping < bestPing) bestPing = result.ping;
        }
        if (mounted) setState(() => _savedProfilePingResults[content] = bestPing == null
            ? '${online}/${completed} ${tr('online', 'متصل')}'
            : '${bestPing} ms · ${online}/${completed}');
      }
      if (mounted) setState(() => _savedProfilePingResults[content] = online == 0
          ? tr('Failed', 'ناموفق') + ' · 0/${servers.length}'
          : '${bestPing} ms · ${online}/${servers.length}');
    } catch (error) {
      if (mounted) setState(() => _savedProfilePingResults[content] = tr('Ping failed', 'پینگ ناموفق'));
      _recordLog('WARNING', 'Saved profile ping failed: ' + error.toString());
    } finally {
      if (mounted) setState(() => _savedProfilePingsInProgress.remove(content));
    }
  }

  Future<void> _pingAllSavedProfiles() async {
    if (_pingingAllSavedProfiles || _savedProfiles.isEmpty) return;
    setState(() => _pingingAllSavedProfiles = true);
    try {
      for (final profile in List<Map<String, String>>.from(_savedProfiles)) {
        if (!mounted) return;
        await _pingSavedProfile(profile);
      }
      if (mounted) showPlusVpnMessage(tr('Ping completed for all saved profiles', 'پینگ همه پروفایل‌ها انجام شد'));
    } finally {
      if (mounted) setState(() => _pingingAllSavedProfiles = false);
    }
  }

  Future<void> _handleSavedProfileAction(Map<String, String> profile, int action) async {
    if (action == 5) { await _moveProfileToGroup(profile); return; }
    final active = profile['content'] == _profileContent;
    if (action == 9) {
      if (active) {
        await _handleProfileAction(9);
      } else {
        await _deleteSavedProfile(profile);
      }
      return;
    }
    if (!active) {
      if (connected) {
        showPlusVpnMessage(tr('Disconnect before using actions on another profile', 'برای اجرای عملیات روی پروفایل دیگر ابتدا اتصال را قطع کنید'));
        return;
      }
      await _switchSavedProfile(profile);
    }
    if (mounted) await _handleProfileAction(action);
  }
  Widget _savedProfilesPanel() => panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [
      Expanded(child: heading(Icons.folder_copy_outlined, tr('All saved profiles', 'همه پروفایل‌های ذخیره‌شده'))),
      OutlinedButton.icon(
        onPressed: _savedProfiles.isEmpty || _pingingAllSavedProfiles ? null : _pingAllSavedProfiles,
        icon: _pingingAllSavedProfiles ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_ping, size: 17),
        label: Text(tr('Ping all', 'پینگ همه')),
      ),
    ]),
    const SizedBox(height: 8),
    if (_savedProfiles.isEmpty)
      Text(tr('No manually saved profiles yet', 'هنوز پروفایل دستی ذخیره نشده است'), style: const TextStyle(color: Colors.blueGrey, fontSize: 12))
    else
      ..._savedProfiles.map((profile) {
        final content = profile['content'] ?? '';
        final active = content == _profileContent;
        final pingingThisProfile = _savedProfilePingsInProgress.contains(content);
        final busy = pingingThisProfile || _pingingAllSavedProfiles;
        final configs = _savedProfilePingResults[content] ?? tr('Not tested', 'تست نشده');
        return Container(
          margin: const EdgeInsets.only(top: 7),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
          decoration: BoxDecoration(color: active ? const Color(0xFFF0F3FF) : const Color(0xFFF7F8FB), borderRadius: BorderRadius.circular(13), border: Border.all(color: active ? const Color(0xFF526DDB) : const Color(0xFFE7EAF0))),
          child: Row(children: [
            CountryFlag(emoji: _savedProfileFlag(profile), width: 35, height: 24),
            const SizedBox(width: 9),
            Expanded(child: InkWell(
              onTap: active || connected ? null : () => _switchSavedProfile(profile),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(profile['name'] ?? tr('Saved profile', 'پروفایل ذخیره‌شده'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text('${profile['group'] == null ? '' : '${profile['group']} · '}${profile['format'] == 'subscription' ? tr('Subscription · Multiple servers', 'اشتراک · چند سرور') : profile['format'] == 'links' ? tr('Single proxy config', 'کانفیگ تکی پروکسی') : profile['format'] == 'conf' ? 'WireGuard' : profile['format'] == 'json' ? 'sing-box JSON' : 'YAML'}  •  $configs', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
              ]),
            )),
            if (active) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.check_circle, color: Color(0xFF16A765), size: 17)),
            IconButton(
              tooltip: tr('Ping this profile', 'پینگ این پروفایل'),
              visualDensity: VisualDensity.compact,
              onPressed: busy ? null : () => _pingSavedProfile(profile),
              icon: pingingThisProfile ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_ping, size: 19, color: Color(0xFF526DDB)),
            ),
            PopupMenuButton<int>(
              tooltip: tr('Profile actions', 'عملیات پروفایل'),
              constraints: const BoxConstraints(minWidth: 0, maxWidth: 230),
              onSelected: (action) => _handleSavedProfileAction(profile, action),
              itemBuilder: (_) => [
                _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
                _profileMenuItem(1, Icons.qr_code, 'اشتراک‌گذاری از طریق QR', 'Share via QR'),
                _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
                _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
                _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
                _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to Group'),
                _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
                _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
                _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
                const PopupMenuItem<int>(enabled: false, height: 1, padding: EdgeInsets.zero, child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844))),
                _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
              ],
              icon: const Icon(Icons.more_vert, size: 21),
            ),
          ]),
        );
      }),
  ]));

  Widget _profilesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [
      Expanded(child: Text('${_savedProfiles.length} ${tr('saved profiles', 'پروفایل ذخیره‌شده')}', style: const TextStyle(color: Colors.blueGrey))),
      FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.add, size: 18), label: Text(tr('Add', 'افزودن'))),
    ]),
    const SizedBox(height: 8),
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 12),
    _savedProfilesPanel(),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.add),
          label: Text(tr('Import profile','وارد کردن پروفایل'))))
    else ...[
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 48, height: 48,
            decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(15)),
            child: const Icon(Icons.insert_drive_file_outlined, color: Color(0xFF526DDB), size: 26)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(selectedProfile, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text(tr('Imported profile','پروفایل واردشده'), style: const TextStyle(color: Colors.blueGrey, fontSize: 12)),
          ])),
          profileMenu(),
        ]),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(child: _statTile(tr('Configurations','کانفیگ‌ها'), _configurations.length.toString(), Icons.dns_outlined)),
          const SizedBox(width: 10),
          Expanded(child: _statTile(tr('Format','فرمت'), _profileFormat.toUpperCase(), Icons.code)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: _editProfile, icon: const Icon(Icons.edit_outlined),
            label: Text(tr('Edit','ویرایش')))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(onPressed: _exportProfile, icon: const Icon(Icons.file_download_outlined),
            label: Text(tr('Export','خروجی')))),
        ]),
      ])),
      const SizedBox(height: 16),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.hub_outlined, tr('Proxy Group', 'گروه‌های پروکسی')),
        const SizedBox(height: 10),
        if (_extractProxyGroups(_profileContent!, _profileFormat).isEmpty)
          Text(tr('No proxy groups declared in this profile', 'در این پروفایل گروه پروکسی تعریف نشده است'),
            style: const TextStyle(color: Colors.blueGrey, fontSize: 12))
        else
          ..._extractProxyGroups(_profileContent!, _profileFormat).map((group) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFFF3F5FF), borderRadius: BorderRadius.circular(16)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.hub_outlined, color: Color(0xFF526DDB)),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(group['name']!, style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(group['type']!.toUpperCase(), style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                  if (group['members']!.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(group['members']!, style: const TextStyle(fontSize: 12), maxLines: 3, overflow: TextOverflow.ellipsis),
                  ],
                ])),
              ]),
            ),
          )),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.hub_outlined, tr('Active engine groups', 'گروه‌های فعال موتور')),
        const SizedBox(height: 8),
        if (!connected || _liveGroups.isEmpty)
          Text(tr('Live group selection appears after the sing-box tunnel starts.', 'انتخاب گروه زنده پس از راه‌اندازی تونل sing-box نمایش داده می‌شود.'),
            style: const TextStyle(fontSize: 12, color: Colors.blueGrey))
        else
          ..._liveGroups.map((group) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${group.tag} • ${group.type.toUpperCase()}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: group.items.map((item) =>
                ChoiceChip(
                  label: Text('${item.tag}${item.urlTestDelay == null ? '' : ' • ${item.urlTestDelay} ms'}'),
                  selected: group.selected == item.tag,
                  onSelected: group.selectable && connected ? (_) async {
                    try {
                      await SingBox.instance.selectOutbound(group.tag, item.tag);
                      _recordLog('INFO', 'Selected ${item.tag} in proxy group ${group.tag}');
                    } catch (error) {
                      _recordLog('ERROR', 'Proxy group selection failed: $error');
                      if (mounted) showPlusVpnMessage(error.toString());
                    }
                  } : null,
                )).toList()),
            ]),
          )),
      ])),
    ],
  ]);

  Future<void> _showDnsSettingsDialog() async {
    if (!SingBox.instance.isInitialized) {
      showPlusVpnMessage(tr('VPN core is not ready yet', 'هسته VPN هنوز آماده نیست'));
      return;
    }
    try {
      final rules = await SingBox.instance.getRoutingRules();
      final dnsController = TextEditingController(text: rules.dnsServers.join('; '));
      final proxyDomainsController = TextEditingController(text: rules.proxyDomains.join('; '));
      final bypassDomainsController = TextEditingController(text: rules.bypassDomains.join('; '));
      final bypassSubnetsController = TextEditingController(text: rules.bypassSubnets.join('; '));
      final proxySubnetsController = TextEditingController(text: rules.proxySubnets.join('; '));
      var blockAds = rules.blockAds;
      var bypassLan = rules.bypassLan;
      var mode = rules.mode;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(tr('DNS & Routing', 'DNS و مسیریابی')),
            content: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('DNS servers (separate with semicolons)', 'سرورهای DNS (با نقطه‌ویرگول جدا کنید)')),
                const SizedBox(height: 8),
                TextField(controller: dnsController, minLines: 2, maxLines: 4,
                  decoration: const InputDecoration(hintText: 'tls://1.1.1.1; https://dns.google/dns-query', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Domains always routed through VPN', 'دامنه‌هایی که همیشه از VPN عبور می‌کنند')),
                const SizedBox(height: 6),
                TextField(controller: proxyDomainsController, minLines: 1, maxLines: 3,
                  decoration: const InputDecoration(hintText: 'example.com; *.example.org', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Domains bypassing VPN', 'دامنه‌هایی که VPN را دور می‌زنند')),
                const SizedBox(height: 6),
                TextField(controller: bypassDomainsController, minLines: 1, maxLines: 3,
                  decoration: const InputDecoration(hintText: 'local.example; intranet.local', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Local subnets bypassing VPN', 'زیرشبکه‌های محلی خارج از VPN')),
                const SizedBox(height: 6),
                TextField(controller: bypassSubnetsController, minLines: 1, maxLines: 2,
                  decoration: const InputDecoration(hintText: '192.168.1.0/24; 10.0.0.0/8', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Subnets always routed through VPN', 'زیرشبکه‌هایی که همیشه از VPN عبور می‌کنند')),
                const SizedBox(height: 6),
                TextField(controller: proxySubnetsController, minLines: 1, maxLines: 2,
                  decoration: const InputDecoration(hintText: '203.0.113.0/24', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                DropdownButtonFormField<SingBoxRoutingMode>(
                  value: mode,
                  decoration: InputDecoration(labelText: tr('Routing mode', 'حالت مسیریابی')),
                  items: [
                    DropdownMenuItem(value: SingBoxRoutingMode.proxyAll, child: Text(tr('Proxy all by default', 'پروکسی برای همه به‌صورت پیش‌فرض'))),
                    DropdownMenuItem(value: SingBoxRoutingMode.proxyListed, child: Text(tr('Proxy listed domains only', 'فقط دامنه‌های فهرست‌شده از پروکسی'))),
                  ],
                  onChanged: (value) => setDialogState(() => mode = value ?? mode),
                ),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('Bypass local network', 'عبور مستقیم شبکه محلی')), value: bypassLan, onChanged: (v) => setDialogState(() => bypassLan = v)),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('Block ads with engine rules', 'مسدودسازی تبلیغات با قوانین موتور')), value: blockAds, onChanged: (v) => setDialogState(() => blockAds = v)),
              ],
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'لغو'))),
              FilledButton(onPressed: () async {
                List<String> splitValues(String value) => value
                    .split(RegExp(r'[;,\r\n]+'))
                    .map((item) => item.trim())
                    .where((item) => item.isNotEmpty)
                    .toSet()
                    .toList();
                final servers = splitValues(dnsController.text);
                try {
                  await SingBox.instance.saveRoutingRules(rules.copyWith(
                    dnsServers: servers,
                    proxyDomains: splitValues(proxyDomainsController.text),
                    bypassDomains: splitValues(bypassDomainsController.text),
                    bypassSubnets: splitValues(bypassSubnetsController.text),
                    proxySubnets: splitValues(proxySubnetsController.text),
                    mode: mode,
                    bypassLan: bypassLan,
                    blockAds: blockAds,
                  ));
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  showPlusVpnMessage(tr('DNS and routing settings saved', 'تنظیمات DNS و مسیریابی ذخیره شد'));
                } catch (error) {
                  showPlusVpnMessage(tr('Could not save settings: ', 'ذخیره تنظیمات ممکن نشد: ') + error.toString());
                }
              }, child: Text(tr('Save', 'ذخیره'))),
            ],
          ),
        ),
      );
      dnsController.dispose();
      proxyDomainsController.dispose();
      bypassDomainsController.dispose();
      bypassSubnetsController.dispose();
      proxySubnetsController.dispose();
    } catch (error) {
      showPlusVpnMessage(tr('Could not load routing settings: ', 'بارگیری تنظیمات مسیریابی ممکن نشد: ') + error.toString());
    }
  }

  Widget _toolsTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.handyman_outlined, tr('Tools', 'ابزارها'),
      tr('Settings, diagnostics and network utilities', 'تنظیمات، عیب‌یابی و ابزارهای شبکه')),
    const SizedBox(height: 16),
    _toolsGroup(tr('Traffic & diagnostics', 'ترافیک و عیب‌یابی'), [
      _toolTile(Icons.receipt_long, tr('Logs', 'گزارش‌ها'), tr('All events, warnings and errors', 'همه رویدادها، هشدارها و خطاها'), _showLogsDialog),
      _toolTile(Icons.swap_vert, tr('Requests', 'درخواست‌ها'), tr('Inspect active and recent network connections', 'مشاهده اتصال‌های فعال و اخیر شبکه'), _showConnectionsDialog),
      _toolTile(Icons.memory, tr('Resources', 'منابع'), tr('Refresh routing rule-sets and inspect update results', 'به‌روزرسانی منابع قوانین مسیریابی و مشاهده نتیجه'), _refreshRuleResources),
      _toolTile(Icons.pie_chart_outline, tr('Traffic usage', 'مصرف ترافیک'), tr('Live upload, download and session totals', 'آمار زنده ارسال، دریافت و مصرف نشست'), _showTrafficUsageDialog),
    ]),
    _toolsGroup(tr('Dashboard extras', 'امکانات تکمیلی داشبورد'), [
      _toolTile(Icons.description_outlined, tr('Profile & import', 'پروفایل و واردکردن'), tr('Current profile, profile actions and configuration counts', 'پروفایل فعلی، عملیات پروفایل و تعداد کانفیگ‌ها'), () => _showDashboardQuickSheet(profiles: true)),
      _toolTile(Icons.speed, tr('Network speed', 'سرعت شبکه'), tr('Live upload and download graphs and totals', 'نمودار زنده و مجموع ارسال و دریافت'), _showTrafficUsageDialog),
      _toolTile(Icons.alt_route, tr('Outbound mode', 'حالت خروجی'), tr('Rule, Global or Direct mode', 'حالت قوانین، جهانی یا مستقیم'), () => showDialog<void>(context: context, builder: (ctx) => AlertDialog(title: Text(tr('Outbound mode', 'حالت خروجی')), content: Column(mainAxisSize: MainAxisSize.min, children: [ListTile(title: Text(tr('Rule', 'قوانین')), onTap: () { Navigator.pop(ctx); _setClashMode('Rule'); }), ListTile(title: Text(tr('Global', 'جهانی')), onTap: () { Navigator.pop(ctx); _setClashMode('Global'); }), ListTile(title: Text(tr('Direct', 'مستقیم')), onTap: () { Navigator.pop(ctx); _setClashMode('Direct'); })])))),
    ]),
    _toolsGroup(tr('Core', 'هسته شبکه'), [
      _toolTile(Icons.vpn_key, tr('Network', 'شبکه'), tr('Engine version and Android VPN system options', 'نسخه موتور و گزینه‌های سیستمی VPN اندروید'), _showNetworkSettingsDialog),
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), _showDnsSettingsDialog),
      _toolTile(Icons.admin_panel_settings, tr('Access control', 'کنترل دسترسی'), tr('Choose Android apps routed through the VPN', 'انتخاب برنامه‌های اندرویدی عبوری از VPN'), _showAppAccessControlDialog),
          ]),
    _toolsGroup(tr('Settings', 'تنظیمات'), [
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
            _toolTile(Icons.backup_outlined, tr('Backup and restore', 'پشتیبان‌گیری و بازیابی'), tr('Export or restore profiles, language and routing rules', 'خروجی و بازیابی پروفایل‌ها، زبان و قوانین مسیریابی'), _showBackupRestoreDialog),
      _toolTile(Icons.palette_outlined, tr('Color palette', 'ترکیب رنگ'), tr('Cold, warm or mixed colors', 'رنگ‌های سرد، گرم یا ترکیبی'), _showAppearanceSettingsDialog, trailing: Text(_paletteLabel(), style: const TextStyle(fontWeight: FontWeight.w700))),
      _toolTile(Icons.dark_mode_outlined, tr('Appearance mode', 'حالت نمایش'), tr('Light, dark or follow system', 'روشن، تاریک یا مطابق سیستم'), _showAppearanceSettingsDialog, trailing: Text(_themeModeLabel(), style: const TextStyle(fontWeight: FontWeight.w700))),
      _toolTile(Icons.settings_outlined, tr('General', 'عمومی'), tr('Notification permission and system VPN preferences', 'مجوز اعلان و تنظیمات سیستمی VPN'), _showGeneralSettingsDialog),
            _toolTile(Icons.developer_mode, tr('Developer mode', 'حالت توسعه‌دهنده'), tr('Core version, platform details and generated config status', 'نسخه هسته، اطلاعات پلتفرم و وضعیت پیکربندی'), _showDeveloperInfoDialog),
    ]),
    _toolsGroup(tr('Other', 'سایر'), [
      _toolTile(Icons.gavel, tr('Disclaimer', 'سلب مسئولیت'), tr('Privacy, security and usage notice', 'اطلاعیه حریم خصوصی، امنیت و استفاده'), () => _showToolDetails('Disclaimer', 'سلب مسئولیت', 'PlusVPN is a client interface in development. VPN protection depends on a working native tunnel; do not assume traffic is protected while the engine is unavailable.', 'PlusVPN در حال توسعه است. حفاظت VPN به تونل بومی فعال وابسته است؛ تا زمان در دسترس نبودن موتور، ترافیک را محافظت‌شده فرض نکنید.')),
      _toolTile(Icons.info_outline, tr('About', 'درباره'), tr('Version and project status', 'نسخه و وضعیت پروژه'), () => _showToolDetails('About PlusVPN', 'درباره PlusVPN', 'PlusVPN Flutter client using the sing-box engine for VPN connectivity, routing, proxy groups, traffic statistics and diagnostics.', 'کلاینت Flutter پروژه PlusVPN با موتور sing-box برای اتصال VPN، مسیریابی، گروه‌های پروکسی، آمار ترافیک و عیب‌یابی.')),
    ]),
  ]);

  String _paletteLabel() {
    final value = appPaletteNotifier.value;
    return value == 'rose' ? tr('Rose', 'رز') : value == 'warm' ? tr('Warm', 'گرم') : value == 'mixed' ? tr('Mixed', 'ترکیبی') : tr('Cold', 'سرد');
  }

  String _themeModeLabel() => switch (appThemeModeNotifier.value) {
    ThemeMode.light => tr('Light', 'روشن'),
    ThemeMode.dark => tr('Dark', 'تاریک'),
    _ => tr('System', 'سیستم'),
  };

  Future<void> _showAppearanceSettingsDialog() async {
    var palette = appPaletteNotifier.value;
    var mode = appThemeModeNotifier.value;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(tr('Appearance', 'ظاهر برنامه')),
          content: SizedBox(
            width: 340,
            child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Color combination', 'ترکیب رنگ'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'harmony',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Harmonized — cool, warm and neutral', 'هماهنگ — سرد، گرم و خنثی')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFF153B46), Color(0xFFD9C9B9), Color(0xFF4B91B8), Color(0xFF142F45), Color(0xFFE16B72)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'ocean',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Ocean — selected palette', 'اقیانوسی — پالت انتخابی شما')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFF07333D), Color(0xFF7EB3CC), Color(0xFFB7D1E6), Color(0xFF418FA9), Color(0xFF9EAFC8)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'rose',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Rose — selected palette', 'رز — پالت انتخابی شما')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFFE91D44), Color(0xFFFAFAFA), Color(0xFF982E44), Color(0xFFF68CA7), Color(0xFFC3949D)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'cold',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Cold — blue, teal, violet', 'سرد — آبی، فیروزه‌ای، بنفش')),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'warm',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Warm — red, orange, amber', 'گرم — قرمز، نارنجی، کهربایی')),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'mixed',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Mixed — cool and warm', 'ترکیبی — سرد و گرم')),
                ),
                const Divider(height: 24),
                Text(tr('Display mode', 'حالت نمایش'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.light,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('White', 'سفید')),
                ),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.dark,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('Black', 'سیاه')),
                ),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.system,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('Auto', 'خودکار')),
                ),
              ],
            )),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'لغو'))),
            FilledButton(
              onPressed: () async {
                appPaletteNotifier.value = palette;
                appThemeModeNotifier.value = mode;
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('plusvpn.appearance.palette', palette);
                await prefs.setString('plusvpn.appearance.mode', mode == ThemeMode.light ? 'light' : mode == ThemeMode.dark ? 'dark' : 'system');
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) setState(() {});
              },
              child: Text(tr('Apply', 'اعمال')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolsGroup(String title, List<Widget> items) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(left: 12, bottom: 10), child: Text(title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF6B4E54)))),
      panel(Column(children: items)),
    ]),
  );

  void _showTrafficUsageDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => StreamBuilder<SingBoxConnectionStats>(
        stream: SingBox.instance.watchConnectionStats(),
        builder: (context, snapshot) {
          final stats = snapshot.data ?? _liveStats;
          return AlertDialog(
            title: Text(tr('Live traffic usage', 'مصرف زنده ترافیک')),
            content: SizedBox(
              width: 360,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _statTile(tr('Upload speed', 'سرعت ارسال'), _formatTrafficRate(stats?.uploadSpeed ?? 0), Icons.arrow_upward),
                const SizedBox(height: 8),
                _statTile(tr('Download speed', 'سرعت دریافت'), _formatTrafficRate(stats?.downloadSpeed ?? 0), Icons.arrow_downward),
                const SizedBox(height: 8),
                _statTile(tr('Uploaded total', 'مجموع ارسال'), _formatTrafficTotal(stats?.uploadTotal ?? 0), Icons.upload),
                const SizedBox(height: 8),
                _statTile(tr('Downloaded total', 'مجموع دریافت'), _formatTrafficTotal(stats?.downloadTotal ?? 0), Icons.download),
                const SizedBox(height: 8),
                _statTile(tr('Session duration', 'مدت نشست'), _formatSessionDuration(stats?.duration), Icons.timer_outlined),
                if (!connected) Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(tr('Connect to start live traffic measurement.', 'برای شروع اندازه‌گیری زنده ترافیک، VPN را وصل کنید.'),
                    style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                ),
              ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
          );
        },
      ),
    );
  }

  Future<void> _showNetworkSettingsDialog() async {
    try {
      final platform = await SingBox.instance.getPlatformVersion() ?? 'Unknown';
      final core = await SingBox.instance.getSingBoxVersion();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Network engine', 'هسته شبکه')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Platform: $platform'),
            const SizedBox(height: 6),
            Text('sing-box: $core'),
            const SizedBox(height: 12),
            Text(tr('DNS and routing rules are configured in the DNS section. Android always-on VPN and kill-switch options are managed by the system.', 'قوانین DNS و مسیریابی در بخش DNS تنظیم می‌شوند. گزینه‌های Always-on VPN و Kill Switch اندروید از تنظیمات سیستم مدیریت می‌شوند.')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            FilledButton(onPressed: () async {
              Navigator.pop(ctx);
              await SingBox.instance.openVpnSettings();
            }, child: Text(tr('System VPN settings', 'تنظیمات VPN سیستم'))),
          ],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not read network engine information: $error', 'خواندن اطلاعات هسته شبکه ممکن نشد: $error'));
    }
  }

  Future<void> _showDeveloperInfoDialog() async {
    try {
      final core = await SingBox.instance.getSingBoxVersion();
      final platform = await SingBox.instance.getPlatformVersion() ?? 'Unknown';
      final config = await SingBox.instance.getLastConfig();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Developer diagnostics', 'عیب‌یابی توسعه‌دهنده')),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('sing-box: $core'),
              Text('Platform: $platform'),
              Text('Tunnel initialized: ' + SingBox.instance.isInitialized.toString()),
              Text('Tunnel connected: ' + SingBox.instance.isConnected.toString()),
              Text('Last generated config: ' + (config == null ? 'not available' : config.length.toString() + ' characters')),
              const SizedBox(height: 10),
              Text(tr('Use Logs to inspect detailed engine and application events.', 'برای مشاهده جزئیات رویدادهای موتور و برنامه، بخش گزارش‌ها را باز کنید.')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            FilledButton(onPressed: () { Navigator.pop(ctx); _showLogsDialog(); },
              child: Text(tr('Open logs', 'مشاهده گزارش‌ها'))),
          ],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Developer diagnostics failed: $error', 'عیب‌یابی توسعه‌دهنده ناموفق بود: $error'));
    }
  }

  Future<void> _showGeneralSettingsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('General settings', 'تنظیمات عمومی')),
        content: Text(tr('Language is controlled by the Language setting. Notification permission and Android always-on VPN are managed through the system.', 'زبان از گزینه زبان تغییر می‌کند. مجوز اعلان و Always-on VPN اندروید از طریق سیستم مدیریت می‌شوند.')),
        actions: [
          TextButton(onPressed: () async {
            Navigator.pop(ctx);
            final granted = await SingBox.instance.requestNotificationPermission();
            if (mounted) showPlusVpnMessage(granted
                ? tr('Notification permission granted', 'مجوز اعلان داده شد')
                : tr('Notification permission was not granted', 'مجوز اعلان داده نشد'));
          }, child: Text(tr('Notification permission', 'مجوز اعلان'))),
          FilledButton(onPressed: () async {
            Navigator.pop(ctx);
            await SingBox.instance.openVpnSettings();
          }, child: Text(tr('System VPN settings', 'تنظیمات VPN سیستم'))),
        ],
      ),
    );
  }

  void _showConnectionsDialog() {
    if (!connected) {
      showPlusVpnMessage(tr('Connect the VPN to inspect live connections', 'برای مشاهده اتصال‌های زنده ابتدا VPN را وصل کنید'));
      return;
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => StreamBuilder<List<SingBoxConnection>>(
        stream: SingBox.instance.watchConnections(),
        builder: (context, snapshot) {
          final connections = snapshot.data ?? const <SingBoxConnection>[];
          return AlertDialog(
            title: Text(tr('Live connections', 'اتصال‌های زنده')),
            content: SizedBox(
              width: 480,
              height: 420,
              child: snapshot.hasError
                  ? Text(snapshot.error.toString())
                  : connections.isEmpty
                      ? Center(child: Text(tr('No connections reported by the core', 'موتور اتصالی گزارش نکرده است')))
                      : ListView.separated(
                          itemCount: connections.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) => ListTile(
                            dense: true,
                            leading: const Icon(Icons.swap_horiz, color: Color(0xFF526DDB)),
                            title: Text(connections[i].toString(), style: const TextStyle(fontSize: 11)),
                          ),
                        ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
          );
        },
      ),
    );
  }

  Future<void> _refreshRuleResources() async {
    try {
      showPlusVpnMessage(tr('Updating routing resources…', 'در حال به‌روزرسانی منابع مسیریابی…'));
      final statuses = await SingBox.instance.updateRuleSets(force: true);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Routing resources', 'منابع مسیریابی')),
          content: SizedBox(
            width: 440,
            height: 360,
            child: statuses.isEmpty
                ? Text(tr('No rule-set resources are configured in the current profile.', 'در پروفایل فعلی منبع rule-set تنظیم نشده است.'))
                : ListView.builder(
                    itemCount: statuses.length,
                    itemBuilder: (_, i) => ListTile(
                      leading: const Icon(Icons.storage),
                      title: Text(statuses[i].toString(), style: const TextStyle(fontSize: 12)),
                    ),
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Resource update failed: $error', 'به‌روزرسانی منابع ناموفق بود: $error'));
    }
  }

  static const MethodChannel _appRoutingChannel = MethodChannel('plusvpn/app_routing');
  static const String _appRoutingModeKey = 'plusvpn.app_routing.mode.v1';
  static const String _appRoutingPackagesKey = 'plusvpn.app_routing.packages.v1';

  Future<void> _showAppAccessControlDialog() async {
    if (!Platform.isAndroid) {
      showPlusVpnMessage(tr('Per-app VPN routing is available on Android only', 'مسیریابی برنامه‌ای فقط در اندروید در دسترس است'));
      return;
    }
    try {
      var showSystemApps = false;
      List<Map> installed = await _appRoutingChannel.invokeListMethod<Map>('getLaunchableApps', {'includeSystem': showSystemApps}) ?? [];
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getStringList(_appRoutingPackagesKey) ?? [];
      var bypassMode = preferences.getBool(_appRoutingModeKey) ?? false;
      final selected = saved.toSet();
      final searchController = TextEditingController();
      if (!mounted) { searchController.dispose(); return; }
      final result = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(tr('Split tunneling · Apps', 'اسپلیت تونل · برنامه‌ها')),
            content: SizedBox(
              width: MediaQuery.sizeOf(ctx).width >= 600 ? 560 : MediaQuery.sizeOf(ctx).width * .94,
              height: MediaQuery.sizeOf(ctx).height * .82,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Choose exactly which installed apps use or bypass the VPN. This is Android per-app routing; it does not change domain or IP routing rules.', 'دقیقاً تعیین کنید کدام برنامه‌های نصب‌شده از VPN عبور کنند یا آن را دور بزنند. این تنظیم مسیریابی برنامه‌ای اندروید است و قوانین دامنه/IP را تغییر نمی‌دهد.')),
                  const SizedBox(height: 12),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, label: Text(tr('Selected apps use VPN', 'فقط انتخاب‌شده‌ها از VPN'))),
                      ButtonSegment(value: true, label: Text(tr('Selected apps bypass VPN', 'انتخاب‌شده‌ها خارج از VPN'))),
                    ],
                    selected: {bypassMode},
                    onSelectionChanged: (value) => setDialogState(() => bypassMode = value.first),
                  ),
                  const SizedBox(height: 8),
                  Text(bypassMode
                    ? tr('All other apps use VPN. Checked apps connect directly.', 'همهٔ برنامه‌های دیگر از VPN عبور می‌کنند؛ برنامه‌های تیک‌خورده مستقیم وصل می‌شوند.')
                    : tr('Only checked apps use VPN. All other apps connect directly.', 'فقط برنامه‌های تیک‌خورده از VPN عبور می‌کنند؛ بقیه مستقیم وصل می‌شوند.'),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(tr('Show system apps', 'نمایش برنامه‌های سیستمی')),
                    subtitle: Text(tr('Include launchable Android system apps in this list', 'برنامه‌های سیستمی قابل اجرا را هم به فهرست اضافه کن')),
                    value: showSystemApps,
                    onChanged: (value) async {
                      showSystemApps = value;
                      final refreshed = await _appRoutingChannel.invokeListMethod<Map>('getLaunchableApps', {'includeSystem': value}) ?? [];
                      setDialogState(() {
                        installed = refreshed;
                        final visiblePackages = installed.map((a) => a['packageName'] as String).toSet();
                        selected.removeWhere((p) => !visiblePackages.contains(p));
                      });
                    },
                  ),
                  TextField(
                    controller: searchController,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: tr('Search app name or package', 'جستجوی نام برنامه یا شناسه بسته'),
                      suffixIcon: searchController.text.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () { searchController.clear(); setDialogState(() {}); }),
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    TextButton(onPressed: () => setDialogState(() => selected.addAll(installed.map((a) => a['packageName'] as String))), child: Text(tr('Select all', 'انتخاب همه'))),
                    TextButton(onPressed: () => setDialogState(selected.clear), child: Text(tr('Clear', 'پاک کردن انتخاب'))),
                    const Spacer(),
                    Text('${selected.length}/${installed.length}'),
                  ]),
                  const Divider(height: 1),
                  Expanded(child: Builder(builder: (_) {
                    final query = searchController.text.trim().toLowerCase();
                    final filteredApps = installed.where((app) {
                      final label = (app['label'] as String? ?? '').toLowerCase();
                      final packageName = (app['packageName'] as String? ?? '').toLowerCase();
                      return query.isEmpty || label.contains(query) || packageName.contains(query);
                    }).toList();
                    return ListView.builder(
                    itemCount: filteredApps.length,
                    itemBuilder: (_, i) {
                      final app = filteredApps[i];
                      final packageName = app['packageName'] as String;
                      final iconData = app['icon'] as String?;
                      return CheckboxListTile(
                        dense: true,
                        secondary: iconData != null && iconData.isNotEmpty
                            ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(base64Decode(iconData), width: 40, height: 40, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.apps)))
                            : const Icon(Icons.apps),
                        value: selected.contains(packageName),
                        title: Text(app['label'] as String? ?? packageName, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(packageName, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onChanged: (checked) => setDialogState(() {
                          if (checked == true) selected.add(packageName); else selected.remove(packageName);
                        }),
                      );
                    },
                  );
                  })),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'انصراف'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Apply', 'اعمال'))),
            ],
          ),
        ),
      );
      searchController.dispose();
      if (result == true) {
        final installedPackages = installed.map((a) => a['packageName'] as String).toSet();
        final selectedPackages = selected.intersection(installedPackages);
        final vpnPackages = bypassMode
            ? installedPackages.difference(selectedPackages).toList()
            : selectedPackages.toList();
        if (vpnPackages.isEmpty) {
          showPlusVpnMessage(tr('At least one app must remain routed through VPN; the engine treats an empty allow-list as all apps.', 'حداقل یک برنامه باید از VPN عبور کند؛ موتور فهرست خالی را به معنی همهٔ برنامه‌ها می‌گیرد.'));
          return;
        }
        await SingBox.instance.setProxyApps(vpnPackages);
        await preferences.setBool(_appRoutingModeKey, bypassMode);
        await preferences.setStringList(_appRoutingPackagesKey, selectedPackages.toList());
        if (mounted) showPlusVpnMessage(tr('Android split-tunneling rules applied', 'قوانین اسپلیت تونل اندروید اعمال شد'));
      }
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not load installed apps or apply routing: $error', 'دریافت برنامه‌ها یا اعمال مسیریابی ناموفق بود: $error'));
    }
  }

  Future<void> _exportFullBackup() async {
    try {
      final rules = await SingBox.instance.exportRoutingRules();
      final payload = jsonEncode({
        'format': 'plusvpn-backup',
        'version': 1,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'persian': persian,
        'selectedProfile': selectedProfile,
        'profiles': _savedProfiles,
        'routingRules': jsonDecode(rules),
      });
      final path = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export PlusVPN backup', 'خروجی پشتیبان PlusVPN'),
        fileName: 'plusvpn-backup.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: Uint8List.fromList(utf8.encode(payload)),
      );
      if (path != null && mounted) showPlusVpnMessage(tr('Backup exported successfully', 'پشتیبان با موفقیت خروجی گرفته شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Backup export failed: $error', 'خروجی پشتیبان ناموفق بود: $error'));
    }
  }

  Future<void> _restoreFullBackup() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowedExtensions: ['json'], withData: true,
    );
    if (picked == null || picked.files.isEmpty || picked.files.single.bytes == null) return;
    try {
      final decoded = jsonDecode(utf8.decode(picked.files.single.bytes!));
      if (decoded is! Map || decoded['format'] != 'plusvpn-backup' ||
          decoded['version'] != 1 || decoded['profiles'] is! List ||
          decoded['routingRules'] is! Map) {
        throw const FormatException('This is not a supported PlusVPN backup.');
      }
      final restoredProfiles = <Map<String, String>>[];
      for (final item in decoded['profiles'] as List) {
        if (item is! Map || item['name'] is! String || item['format'] is! String || item['content'] is! String) {
          throw const FormatException('A saved profile in the backup is malformed.');
        }
        final record = {
          'name': item['name'] as String,
          'format': item['format'] as String,
          'content': item['content'] as String,
        };
        if (!_validateProfile(record['content']!, record['format']!)) {
          throw const FormatException('Invalid profile in backup.');
        }
        restoredProfiles.add(record);
      }
      await SingBox.instance.importRoutingRules(jsonEncode(decoded['routingRules']));
      _savedProfiles
        ..clear()
        ..addAll(restoredProfiles);
      final preferredName = decoded['selectedProfile'] is String ? decoded['selectedProfile'] as String : null;
      final selected = _savedProfiles.where((p) => p['name'] == preferredName).firstOrNull ??
          (_savedProfiles.isNotEmpty ? _savedProfiles.first : null);
      _runtimeServerConfigs = [];
      _activeConfigurationIndex = -1;
      if (mounted) setState(() {
        persian = decoded['persian'] == true;
        selectedProfile = selected?['name'] ?? tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileFormat = selected?['format'] ?? 'yaml';
        _profileContent = selected?['content'];
        hasProfile = selected != null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
        if (selected != null) _refreshConfigurations(_profileContent!, _profileFormat);
      });
      await _persistProfile();
      await _persistLanguage();
      if (mounted) showPlusVpnMessage(tr('Backup restored successfully', 'بازیابی پشتیبان با موفقیت انجام شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Backup restore failed: $error', 'بازیابی پشتیبان ناموفق بود: $error'));
    }
  }

  void _showBackupRestoreDialog() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.file_upload_outlined), title: Text(tr('Export full backup', 'خروجی پشتیبان کامل')),
          subtitle: Text(tr('Profiles, language and routing rules', 'پروفایل‌ها، زبان و قوانین مسیریابی')),
          onTap: () { Navigator.pop(ctx); _exportFullBackup(); }),
        ListTile(leading: const Icon(Icons.file_download_outlined), title: Text(tr('Restore backup', 'بازیابی پشتیبان')),
          subtitle: Text(tr('Replace local profiles and routing settings', 'جایگزینی پروفایل‌ها و تنظیمات مسیریابی محلی')),
          onTap: () { Navigator.pop(ctx); _restoreFullBackup(); }),
      ])),
    );
  }

  void _showLogsDialog() {
    var filter = 0;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final entries = _runtimeLogs.where((e) =>
            filter == 0 ||
            (filter == 1 && e['level'] == 'ERROR') ||
            (filter == 2 && e['level'] == 'WARNING')).toList();
          return AlertDialog(
            title: Text(tr('Application logs', 'گزارش‌های برنامه')),
            content: SizedBox(
              width: 440,
              height: 390,
              child: Column(children: [
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(value: 0, label: Text(tr('All', 'همه')), icon: const Icon(Icons.list_alt)),
                    ButtonSegment(value: 1, label: Text(tr('Error', 'خطا')), icon: const Icon(Icons.error_outline)),
                    ButtonSegment(value: 2, label: Text(tr('Warning', 'هشدار')), icon: const Icon(Icons.warning_amber_outlined)),
                  ],
                  selected: {filter},
                  onSelectionChanged: (v) => setDialogState(() => filter = v.first),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: entries.isEmpty
                    ? Center(child: Text(tr('No matching logs yet', 'هنوز گزارشی مطابق فیلتر نیست')))
                    : ListView.separated(
                        itemCount: entries.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final e = entries[i];
                          final level = e['level'] ?? 'INFO';
                          final color = level == 'ERROR'
                            ? const Color(0xFFED1844)
                            : level == 'WARNING' ? const Color(0xFFE59A26) : const Color(0xFF526DDB);
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              level == 'ERROR' ? Icons.error_outline
                                : level == 'WARNING' ? Icons.warning_amber_outlined : Icons.info_outline,
                              color: color,
                            ),
                            title: Text(e['message'] ?? '', style: const TextStyle(fontSize: 12)),
                            subtitle: Text(e['time'] ?? '', style: const TextStyle(fontSize: 10)),
                          );
                        },
                      ),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: _exportLogs, child: Text(tr('Export TXT', 'خروجی TXT'))),
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            ],
          );
        },
      ),
    );
  }

  void _showToolDetails(String titleEn, String titleFa, String bodyEn, String bodyFa) {
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr(titleEn, titleFa)),
      content: SingleChildScrollView(child: Text(tr(bodyEn, bodyFa))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
    ));
  }

  Widget _statTile(String label, String value, IconData icon) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(18)),
    child: Row(children: [
      Icon(icon, color: Theme.of(context).colorScheme.primary, size: 21),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
      ])),
    ]),
  );

  Widget _toolTile(IconData icon, String title, String subtitle, VoidCallback action, {Widget? trailing}) =>
    ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      leading: Container(width: 42, height: 42,
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: Theme.of(context).colorScheme.primary)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget panel(Widget child) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(30),
      boxShadow: [BoxShadow(color: Colors.black.withOpacity(.05), blurRadius: 18, offset: const Offset(0,7))],
    ),
    child: child,
  );
  Widget dashboardPanel(Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border.all(
          color: scheme.outlineVariant.withOpacity(
            Theme.of(context).brightness == Brightness.dark ? .72 : .92,
          ),
          width: 1.25,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withOpacity(
              Theme.of(context).brightness == Brightness.dark ? .20 : .075,
            ),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }
  Widget pill(String text, {Color color = const Color(0xFFE9ECFF)}) => Container(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)), child: Text(text, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)));
  Widget heading(IconData icon, String text) => Row(children: [Icon(icon, size: 19), const SizedBox(width: 8), Text(text, style: const TextStyle(fontSize: 17, height: 1.1, fontWeight: FontWeight.w700))]);
  String _formatTrafficRate(num value) => value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(2)} MB/s' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB/s' : '${value.toStringAsFixed(0)} B/s';
  String _formatTrafficTotal(num value) => value >= 1024 * 1024 * 1024 ? '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB' : value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(1)} MB' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB' : '${value.toStringAsFixed(0)} B';
  Widget speedCard(IconData icon, String text, {bool red = false, String value = '0 B/s', String total = '0 B', List<double> samples = const []}) => Container(
    padding: const EdgeInsets.fromLTRB(9, 8, 9, 5),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      border: Border.all(
        color: Theme.of(context).colorScheme.outlineVariant.withOpacity(
          Theme.of(context).brightness == Brightness.dark ? .70 : .88,
        ),
        width: 1,
      ),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(fontSize: 20, height: 1.05, fontWeight: FontWeight.bold)),
      Text('Total $total', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      const SizedBox(height: 4),
      SizedBox(height: 22, width: double.infinity,
        child: CustomPaint(painter: TrafficSparklinePainter(
          color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB),
          samples: List<double>.of(samples),
        ))),
    ]),
  );
  Future<void> _setClashMode(String mode) async {
    if (!connected) {
      showPlusVpnMessage(tr('Connect the VPN before changing routing mode', 'برای تغییر حالت مسیریابی ابتدا VPN را وصل کنید'));
      return;
    }
    try {
      await SingBox.instance.setClashMode(mode);
      _recordLog('INFO', 'Routing mode changed to $mode');
    } catch (error) {
      _recordLog('ERROR', 'Could not change routing mode: $error');
      if (mounted) showPlusVpnMessage(tr('Could not change routing mode: $error', 'تغییر حالت مسیریابی ممکن نشد: $error'));
    }
  }

  Widget mode(String text, IconData icon, bool active, VoidCallback onTap) =>
    Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF526DDB) : const Color(0xFFF0F1FC),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(children: [
          Icon(icon, color: active ? Colors.white : Colors.indigo),
          Text(text, style: TextStyle(color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w600)),
        ]),
      ),
    ));

  String _formatSessionDuration(Duration? duration) {
    if (duration == null) return '—';
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }
  Widget count(String n, String label) => Column(children: [Text(n, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)), Text(label)]);
  Widget nav(IconData icon, String label, int index) {
    final active = _activeTab == index;
    const accent = Color(0xFF526DDB);
    const indicator = Color(0xFFE9ECFF);
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() => _activeTab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: BoxDecoration(
              color: active ? indicator : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: Tween<double>(begin: .88, end: 1).animate(animation), child: child),
                ),
                child: Icon(icon, key: ValueKey(active), size: 19,
                  color: active ? accent : Colors.blueGrey),
              ),
              const SizedBox(height: 2),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: active ? accent : Colors.blueGrey,
                  fontSize: 9.5, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
            ]),
          ),
        ),
      ),
    );
  }
}

class PlusVpnMark extends StatelessWidget {
  const PlusVpnMark({super.key, this.size = 64});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size, height: size,
    child: CustomPaint(painter: _PlusVpnMarkPainter()),
  );
}

class _PlusVpnMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final bounds = Offset.zero & Size(side, side);
    final background = Paint()..color = const Color(0xFFED1844);
    canvas.drawRect(bounds, background);

    final thickness = side * .146;
    final arm = side * .467;
    final left = (side - arm) / 2;
    final top = (side - arm) / 2;
    final shadow = Paint()
      ..color = Colors.black.withOpacity(.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
    final white = Paint()..color = Colors.white;
    final cross = Path()
      ..addRect(Rect.fromLTWH(left, top + (arm - thickness) / 2, arm, thickness))
      ..addRect(Rect.fromLTWH(left + (arm - thickness) / 2, top, thickness, arm));
    canvas.save();
    canvas.translate(side * .018, side * .022);
    canvas.drawPath(cross, shadow);
    canvas.restore();
    canvas.drawPath(cross, white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class CountryFlag extends StatelessWidget {
  const CountryFlag({super.key, required this.emoji, this.width = 48, this.height = 30});

  final String emoji;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: const Color(0xFFFFF8FA),
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: const Color(0x1F26324A)),
      boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 3, offset: Offset(0, 1))],
    ),
    clipBehavior: Clip.antiAlias,
    child: emoji == '🌐'
        ? const CustomPaint(painter: _PixelWorldMapPainter(), size: Size.infinite)
        : Text(emoji, style: TextStyle(fontSize: height * .78, height: 1), textAlign: TextAlign.center),
  );
}

class _PixelWorldMapPainter extends CustomPainter {
  const _PixelWorldMapPainter();

  static const _map = <String>[
    '.....####........###..',
    '....######.......####.',
    '..#########......####.',
    '.##########...########',
    '.#########....########',
    '..######......#######.',
    '....####.......#####..',
    '.....###.......####...',
    '......##........##....',
    '.......#..............',
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rows = _map.length;
    final columns = _map.first.length;
    final cell = (size.width / columns).clamp(1.0, size.height / rows).toDouble();
    final pixel = cell * .78;
    final mapWidth = columns * cell;
    final mapHeight = rows * cell;
    final left = (size.width - mapWidth) / 2;
    final top = (size.height - mapHeight) / 2;
    final paint = Paint()..color = const Color(0xFF1684D8);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        if (_map[y][x] == '#') {
          canvas.drawRect(
            Rect.fromLTWH(left + x * cell + (cell - pixel) / 2,
                top + y * cell + (cell - pixel) / 2, pixel, pixel),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelWorldMapPainter oldDelegate) => false;
}


class TrafficSparklinePainter extends CustomPainter {
  TrafficSparklinePainter({required this.color, required this.samples});
  final Color color;
  final List<double> samples;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color.withOpacity(.7)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path();
    if (samples.length < 2 || samples.every((value) => value <= 0)) {
      final baseline = size.height - 5;
      path.moveTo(0, baseline);
      path.lineTo(size.width, baseline);
    } else {
      var maximum = 0.0;
      for (final value in samples) {
        if (value > maximum) maximum = value;
      }
      final span = (size.height - 8).clamp(1.0, size.height).toDouble();
      for (var i = 0; i < samples.length; i++) {
        final x = samples.length == 1 ? 0.0 : size.width * i / (samples.length - 1);
        final y = size.height - 4 - (samples[i] / maximum) * span;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant TrafficSparklinePainter oldDelegate) {
    if (oldDelegate.color != color || oldDelegate.samples.length != samples.length) return true;
    for (var i = 0; i < samples.length; i++) {
      if (oldDelegate.samples[i] != samples[i]) return true;
    }
    return false;
  }
}
, multiLine: true).firstMatch(content)?.group(1)?.trim();
      if (endpoint == null || endpoint.isEmpty) return [];
      final separator = endpoint.lastIndexOf(':');
      return [{'name': profile['name'] ?? 'WireGuard', 'host': separator > 0 ? endpoint.substring(0, separator).replaceAll(RegExp(r'^\[|\]
    final normalized = name.toUpperCase().replaceAll(RegExp(r'[^A-Z]+'), ' ');
    const aliases = <String, String>{
      'GERMANY': 'DE', 'DEUTSCHLAND': 'DE', 'USA': 'US', 'UNITED STATES': 'US',
      'AMERICA': 'US', 'UK': 'GB', 'UNITED KINGDOM': 'GB', 'BRITAIN': 'GB',
      'FRANCE': 'FR', 'NETHERLANDS': 'NL', 'HOLLAND': 'NL', 'JAPAN': 'JP',
      'SINGAPORE': 'SG', 'CANADA': 'CA', 'TURKEY': 'TR', 'TURKIYE': 'TR',
      'SWITZERLAND': 'CH', 'SWEDEN': 'SE', 'FINLAND': 'FI', 'NORWAY': 'NO',
      'ITALY': 'IT', 'SPAIN': 'ES', 'AUSTRALIA': 'AU', 'RUSSIA': 'RU',
      'POLAND': 'PL', 'UAE': 'AE', 'HONG KONG': 'HK', 'INDIA': 'IN',
      'BRAZIL': 'BR', 'KOREA': 'KR',
    };
    for (final entry in aliases.entries) {
      if (normalized.contains(entry.key)) return entry.value;
    }
    return null;
  }

  String _flagEmoji(String? countryCode) {
    if (countryCode == null || countryCode.length != 2) return '🌐';
    return String.fromCharCodes(countryCode.toUpperCase().codeUnits
        .map((unit) => 0x1F1E6 + unit - 0x41));
  }
  String tr(String en, String fa) => persian ? fa : en;

  void showPlusVpnMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      backgroundColor: const Color(0xFFED1844),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      duration: const Duration(seconds: 3),
    ));
  }

  Future<void> _renameProfile() async {
    if (!hasProfile) return;
    final controller = TextEditingController(text: selectedProfile);
    final renamed = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Rename profile', 'تغییر نام پروفایل')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Profile name', 'نام پروفایل')),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    final value = renamed?.trim();
    if (value != null && value.isNotEmpty && mounted) {
      setState(() => selectedProfile = value);
      await _persistProfile();
      showPlusVpnMessage(tr('Profile name updated', 'نام پروفایل تغییر کرد'));
    }
    controller.dispose();
  }

  bool _isSupportedShareLink(String line) => RegExp(
    r'^(vless|vmess|trojan|ss|ssr|hysteria2|hy2|tuic|wireguard|wg|socks4|socks5h|socks5|socks|https?)://',
    caseSensitive: false,
  ).hasMatch(line.trim());

  String? _normalizeShareLinkSubscription(String content) {
    List<String> cleanLines(String value) => value
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty &&
            !line.startsWith('#') &&
            !line.toLowerCase().startsWith('subscription-userinfo:'))
        .toList();

    bool isLinkList(String value) {
      final lines = cleanLines(value);
      return lines.isNotEmpty && lines.every(_isSupportedShareLink);
    }

    String? decode(String value) {
      try {
        final compact = value.replaceAll(RegExp(r'\s+'), '');
        final normalized = compact.replaceAll('-', '+').replaceAll('_', '/');
        final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
        return utf8.decode(base64.decode(padded), allowMalformed: false).trim();
      } catch (_) {
        return null;
      }
    }

    final trimmed = content.trim();
    if (isLinkList(trimmed)) return cleanLines(trimmed).join('\n');

    final decoded = decode(trimmed);
    if (decoded != null && isLinkList(decoded)) return cleanLines(decoded).join('\n');

    final decodedLines = <String>[];
    for (final line in cleanLines(trimmed)) {
      if (_isSupportedShareLink(line)) {
        decodedLines.add(line);
        continue;
      }
      final decodedLine = decode(line);
      if (decodedLine == null || !_isSupportedShareLink(decodedLine)) return null;
      decodedLines.add(decodedLine);
    }
    return decodedLines.isEmpty ? null : decodedLines.join('\n');
  }

  String _detectProfileFormat(String content, {String? extension}) {
    final trimmed = content.trimLeft();
    if (trimmed.startsWith('[Interface]')) return 'conf';
    if (_normalizeShareLinkSubscription(content) != null) return 'links';
    if (extension?.toLowerCase() == 'json' || trimmed.startsWith('{') || trimmed.startsWith('[')) return 'json';
    if (extension?.toLowerCase() == 'txt') return 'links';
    return 'yaml';
  }

  bool _validateProfile(String content, String format) {
    if (format == 'links' || _normalizeShareLinkSubscription(content) != null) {
      return _normalizeShareLinkSubscription(content) != null;
    }
    if (format == 'conf') {
      final hasInterface = RegExp(
        r'^\s*\[Interface\]\s*$',
        multiLine: true,
      ).hasMatch(content);
      final hasPeer = RegExp(
        r'^\s*\[Peer\]\s*$',
        multiLine: true,
      ).hasMatch(content);
      final hasPrivateKey = RegExp(
        r'^\s*PrivateKey\s*=\s*\S+',
        multiLine: true,
      ).hasMatch(content);
      return hasInterface && hasPeer && hasPrivateKey;
    }
    try {
      final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML, JSON or WireGuard .conf profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML، JSON یا WireGuard conf وارد کنید'));
      return;
    }
    final controller = TextEditingController(text: _profileContent);
    final edited = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Edit profile', 'ویرایش پروفایل')),
        content: SizedBox(
          width: 560,
          child: TextField(
            controller: controller,
            autofocus: true,
            minLines: 10,
            maxLines: 18,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: tr('Paste profile content', 'محتوای پروفایل را وارد کنید'),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    controller.dispose();
    if (edited == null || !mounted) return;
    if (!_validateProfile(edited, _profileFormat)) {
      showPlusVpnMessage(tr('Invalid profile syntax; changes were not saved', 'ساختار پروفایل معتبر نیست؛ تغییرات ذخیره نشد'));
      return;
    }
    final previousContent = _profileContent;
    setState(() {
      _profileContent = edited;
      _refreshConfigurations(edited, _profileFormat);
    });
    await _persistProfile(previousContent: previousContent);
    showPlusVpnMessage(tr('Profile content updated', 'محتوای پروفایل به‌روزرسانی شد'));
  }

  Future<void> _deleteProfile() async {
    if (!hasProfile) return;
    if (connected) {
      showPlusVpnMessage(tr('Disconnect before removing the active profile', 'برای حذف پروفایل فعال ابتدا اتصال را قطع کنید'));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Delete profile?', 'حذف پروفایل؟')),
        content: Text(tr('This removes the profile from the current app view.', 'این کار پروفایل را از فهرست فعلی برنامه حذف می‌کند.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tr('Cancel', 'انصراف'))),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr('Delete', 'حذف'), style: const TextStyle(color: Color(0xFFED1844))),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      _savedProfiles.removeWhere((p) => p['content'] == _profileContent);
      final next = _savedProfiles.isNotEmpty ? _savedProfiles.first : null;
      setState(() {
        hasProfile = next != null;
        selectedProfile = next?['name'] ?? tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileFormat = next?['format'] ?? 'yaml';
        _profileContent = next?['content'];
        _configurations = [];
        _selectedConfigurationIndex = 0;
        if (next != null && _profileContent != null) {
          hasProfile = _validateProfile(_profileContent!, _profileFormat);
          if (hasProfile) _refreshConfigurations(_profileContent!, _profileFormat);
        }
      });
      await _persistProfile();
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
      if (_profileFormat == 'conf') return null;
      final dynamic decoded = _profileFormat == 'json' ? jsonDecode(content) : loadYaml(content);
      if (decoded is! Map) return null;
      for (final entry in decoded.entries) {
        final key = entry.key.toString().toLowerCase().replaceAll('-', '_');
        if (key == 'subscription' || key == 'subscription_url' || key == 'subscriptionurl') {
          final value = entry.value;
          if (value is String) {
            final uri = Uri.tryParse(value.trim());
            if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty) {
              return uri.toString();
            }
          }
        }
      }
    } catch (_) {
      // Invalid content is rejected during import/edit validation.
    }
    return null;
  }

  Future<void> _copySubscriptionLink() async {
    final link = _profileFormat == 'links'
        ? _normalizeShareLinkSubscription(_profileContent ?? '')
        : _subscriptionLink();
    if (link == null) {
      showPlusVpnMessage(tr(
        'No subscription URL or share-link list was found in this profile',
        'آدرس اشتراک یا فهرست لینک سرورها در این پروفایل پیدا نشد',
      ));
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) {
      showPlusVpnMessage(tr('Subscription link copied', 'لینک اشتراک کپی شد'));
    }
  }

  Future<void> _exportProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a profile before exporting', 'برای خروجی گرفتن ابتدا پروفایل وارد کنید'));
      return;
    }
    final extension = _profileFormat == 'json'
        ? 'json'
        : _profileFormat == 'conf' ? 'conf' : (_profileFormat == 'links' || _profileFormat == 'subscription') ? 'txt' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || !hasProfile) {
      fileName = 'plusvpn-profile.$extension';
    } else if (!fileName.toLowerCase().endsWith('.$extension')) {
      fileName = '$fileName.$extension';
    }
    try {
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export profile', 'ذخیره فایل پروفایل'),
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [extension],
        bytes: Uint8List.fromList(utf8.encode(_profileContent!)),
      );
      if (!mounted) return;
      if (savedPath == null) return;
      showPlusVpnMessage(tr('Profile exported successfully', 'فایل پروفایل با موفقیت خروجی گرفته شد'));
    } catch (error) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not export profile', 'خروجی گرفتن از پروفایل ممکن نشد'));
    }
  }

  Future<void> _testConfigurationPing(int index, {required bool tcp}) async {
    if (index < 0 || index >= _configurations.length || !hasProfile || _profileContent == null) return;
    final config = _configurations[index];
    setState(() => config['ping'] = tr('Testing…', 'در حال تست…'));
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (index >= _runtimeServerConfigs.length) {
        throw const FormatException('The selected proxy could not be resolved by sing-box.');
      }
      final result = await SingBox.instance.ping(
        _runtimeServerConfigs[index],
        method: tcp ? SingBoxPingMethod.tcp : SingBoxPingMethod.proxyHead,
        timeout: const Duration(seconds: 12),
      );
      if (!mounted) return;
      if (result.success) {
        setState(() => config['ping'] = '${result.ping} ms');
        showPlusVpnMessage(tr(
          "${tcp ? 'TCP' : 'Proxy'} ping: ${result.ping} ms",
          "پینگ ${tcp ? 'TCP' : 'پروکسی'}: ${result.ping} میلی‌ثانیه",
        ));
      } else {
        setState(() => config['ping'] = tr('Failed', 'ناموفق'));
        showPlusVpnMessage(result.errorMessage ?? tr('Ping test failed', 'تست پینگ ناموفق بود'));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Failed', 'ناموفق'));
      showPlusVpnMessage(tr('Ping test failed: $error', 'تست پینگ ناموفق بود: $error'));
    }
  }

  Future<void> _testConfigurationTcpPing(int index) =>
      _testConfigurationPing(index, tcp: true);

  Future<void> _testConfigurationProxyPing(int index) =>
      _testConfigurationPing(index, tcp: false);

  Future<void> _selectConfiguration(int index) async {
    if (index < 0 || index >= _configurations.length) return;
    if (!connected) {
      setState(() => _selectedConfigurationIndex = index);
      return;
    }
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (index >= _runtimeServerConfigs.length) {
        throw const FormatException('Selected server is not available in the active profile.');
      }
      final server = _runtimeServerConfigs[index];
      final group = _liveGroups.where((candidate) =>
          candidate.items.any((item) => item.tag == server.name)).firstOrNull;
      if (group == null) {
        throw StateError('The selected server is not present in the active sing-box selector group.');
      }
      await SingBox.instance.selectOutbound(group.tag, server.name);
      await SingBox.instance.setActiveServerConfig(server.id);
      if (mounted) setState(() {
        _selectedConfigurationIndex = index;
        _activeConfigurationIndex = index;
      });
      _recordLog('INFO', 'Selected proxy server ${server.name}');
      if (mounted) showPlusVpnMessage(tr('Server switched: ${server.name}', 'سرور تغییر کرد: ${server.name}'));
    } catch (error) {
      _recordLog('ERROR', 'Server selection failed: $error');
      if (mounted) showPlusVpnMessage(tr('Could not switch server: $error', 'تغییر سرور ممکن نشد: $error'));
    }
  }

  Future<SingBoxServerConfig> _getServerConfigAt(int index) async {
    if (_runtimeServerConfigs.length != _configurations.length) {
      _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
    }
    if (index < 0 || index >= _runtimeServerConfigs.length) {
      throw const FormatException('Could not resolve the selected server profile.');
    }
    return _runtimeServerConfigs[index];
  }

  String _shareTextForServer(SingBoxServerConfig server) {
    if (server.link != null && server.link!.isNotEmpty) return server.link!;
    if (server.outbound != null) {
      try {
        return SingBoxShareLink.toLink(server.outbound!);
      } catch (_) {}
    }
    return server.config;
  }

  Future<void> _showQrCode(String data, String title) async {
    if (data.length > 2400) {
      showPlusVpnMessage(tr(
        'This content is too large for a reliable QR code. Use Share or Export instead.',
        'محتوا برای QR مطمئن بیش از حد بزرگ است؛ از اشتراک‌گذاری یا خروجی فایل استفاده کنید.',
      ));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 280,
          height: 300,
          child: Column(children: [
            Expanded(child: QrImageView(
              data: data,
              version: QrVersions.auto,
              size: 260,
              backgroundColor: Colors.white,
              errorCorrectionLevel: QrErrorCorrectLevel.M,
            )),
            Text(tr('Scan to import this configuration', 'برای واردکردن این کانفیگ اسکن کنید'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
      ),
    );
  }

  Future<void> _shareProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a profile before sharing', 'برای اشتراک‌گذاری ابتدا پروفایل وارد کنید'));
      return;
    }
    try {
      await Share.share(_profileContent!, subject: selectedProfile);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not open the share sheet: $error', 'بازکردن منوی اشتراک‌گذاری ممکن نشد: $error'));
    }
  }

  Future<void> _showProfileQr() async {
    if (!hasProfile || _profileContent == null) return;
    await _showQrCode(_profileContent!, selectedProfile);
  }

  Future<void> _shareConfiguration(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await Share.share(_shareTextForServer(server), subject: server.name);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not share this configuration: $error', 'اشتراک‌گذاری این کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _showConfigurationQr(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await _showQrCode(_shareTextForServer(server), server.name);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not create QR code: $error', 'ساخت QR ممکن نشد: $error'));
    }
  }

  Future<void> _copyConfigurationLink(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await Clipboard.setData(ClipboardData(text: _shareTextForServer(server)));
      if (mounted) showPlusVpnMessage(tr('Configuration copied to clipboard', 'کانفیگ در کلیپ‌بورد کپی شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not copy configuration: $error', 'کپی کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _exportConfiguration(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      final text = _shareTextForServer(server);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export configuration', 'خروجی کانفیگ'),
        fileName: '${server.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')}.txt',
        type: FileType.custom,
        allowedExtensions: ['txt'],
        bytes: Uint8List.fromList(utf8.encode(text)),
      );
      if (path != null && mounted) showPlusVpnMessage(tr('Configuration exported', 'کانفیگ خروجی گرفته شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not export configuration: $error', 'خروجی کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _handleConfigurationAction(int index, int action) async {
    if (index < 0 || index >= _configurations.length) return;
    setState(() => _selectedConfigurationIndex = index);
    final currentName = _configurations[index]['name'] ?? 'Config ${index + 1}';
    switch (action) {
      case 4:
        final controller = TextEditingController(text: currentName);
        final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
          title: Text(tr('Rename configuration', 'تغییر نام کانفیگ')),
          content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(labelText: tr('Configuration name', 'نام کانفیگ'))),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(tr('Save', 'ذخیره')))],
        ));
        controller.dispose();
        if (value != null && value.trim().isNotEmpty && mounted) {
          setState(() => _configurations[index]['name'] = value.trim());
          showPlusVpnMessage(tr('Configuration renamed', 'نام کانفیگ تغییر کرد'));
        }
        return;
      case 9:
        final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text(tr('Delete configuration?', 'حذف کانفیگ؟')),
          content: Text(tr('Remove this configuration from the current list?', 'این کانفیگ از فهرست فعلی حذف شود؟')),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'انصراف'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Delete', 'حذف'), style: const TextStyle(color: Color(0xFFED1844))))],
        ));
        if (confirmed == true && mounted) {
          setState(() {
            _configurations.removeAt(index);
            if (_configurations.isEmpty) _selectedConfigurationIndex = 0;
            else if (_selectedConfigurationIndex >= _configurations.length) _selectedConfigurationIndex = _configurations.length - 1;
          });
          showPlusVpnMessage(tr('Configuration removed from the current list', 'کانفیگ از فهرست فعلی حذف شد'));
        }
        return;
      case 7:
        await _testConfigurationTcpPing(index);
        return;
      case 8:
        await _testConfigurationProxyPing(index);
        return;
      case 3:
        showPlusVpnMessage(tr('Per-config editing needs a config-specific parser/editor', 'ویرایش مستقل کانفیگ به ویرایشگر اختصاصی نیاز دارد'));
        return;
      case 0:
        await _shareConfiguration(index);
        return;
      case 1:
        await _showConfigurationQr(index);
        return;
      case 2:
        await _copyConfigurationLink(index);
        return;
      case 5:
        showPlusVpnMessage(tr('Create a proxy group in the imported profile to group this server.', 'برای گروه‌بندی این سرور، گروه پروکسی را در پروفایل واردشده تعریف کنید.'));
        return;
      case 6:
        await _exportConfiguration(index);
        return;
    }
  }

  Future<void> _moveProfileToGroup(Map<String, String> profile) async {
    final controller = TextEditingController(text: profile['group'] ?? '');
    final group = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Move to Group', 'انتقال به گروه')),
        content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(labelText: tr('Group name', 'نام گروه'), hintText: tr('e.g. Work, Travel, Favorites', 'مثلاً کاری، سفر، موردعلاقه'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    controller.dispose();
    if (group == null || group.isEmpty) return;
    profile['group'] = group;
    await _secureStore.write(key: _profilesSecretKey, value: jsonEncode(_savedProfiles));
    if (mounted) {
      setState(() {});
      showPlusVpnMessage(tr('Profile moved to $group', 'پروفایل به گروه $group منتقل شد'));
    }
  }

  Future<void> _handleProfileAction(int action) async {
    switch (action) {
      case 0:
        await _shareProfile();
        return;
      case 1:
        await _showProfileQr();
        return;
      case 2:
        _copySubscriptionLink();
        return;
      case 5:
        final profile = _savedProfiles.where((p) => p['content'] == _profileContent).firstOrNull;
        if (profile != null) await _moveProfileToGroup(profile);
        return;
      case 6:
        _exportProfile();
        return;
      case 3:
        _editProfile();
        return;
      case 4:
        _renameProfile();
        return;
      case 9:
        _deleteProfile();
        return;
      case 7:
        if (_configurations.isEmpty) {
          showPlusVpnMessage(tr('No proxy is available to test', 'پروکسی‌ای برای آزمایش وجود ندارد'));
        } else {
          await _testConfigurationTcpPing(_selectedConfigurationIndex);
        }
        return;
      case 8:
        if (_configurations.isEmpty) {
          showPlusVpnMessage(tr('No proxy is available to test', 'پروکسی‌ای برای آزمایش وجود ندارد'));
        } else {
          await _testConfigurationProxyPing(_selectedConfigurationIndex);
        }
        return;
      default:
        showPlusVpnMessage(tr('This action is not available for the current profile', 'این عملیات برای پروفایل فعلی در دسترس نیست'));
    }
  }

  Widget profileMenu() => PopupMenuButton<int>(
    tooltip: tr('Profile actions', 'عملیات پروفایل'),
    constraints: const BoxConstraints(minWidth: 0, maxWidth: 230),
    onSelected: _handleProfileAction,
    itemBuilder: (context) => [
      _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
      _profileMenuItem(1, Icons.qr_code, 'اشتراک‌گذاری از طریق QR', 'Share via QR'),
      _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
      _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
      _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
      _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to Group'),
      _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
      _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
      _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
      const PopupMenuItem<int>(
        enabled: false,
        height: 1,
        padding: EdgeInsets.zero,
        child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844)),
      ),
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert, size: 26),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) {
    // Keep ordinary actions compact on one line; only the subscription-link
    // action gets extra height when its localized label needs a second line.
    final label = tr(en, fa);
    final wraps = value == 2;
    return PopupMenuItem<int>(
      value: value,
      height: wraps ? 48 : 38,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 0),
      child: SizedBox(
        width: 190,
        child: Row(
          textDirection: TextDirection.rtl,
          children: [
            Icon(icon, size: 18, color: destructive ? const Color(0xFFED1844) : null),
            const SizedBox(width: 7),
            Expanded(child: Text(
              label,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.right,
              maxLines: wraps ? 2 : 1,
              softWrap: wraps,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.08,
                color: destructive ? const Color(0xFFED1844) : null,
                fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
              ),
            )),
          ],
        ),
      ),
    );
  }

  Future<void> _importProfileContent(String content, String format, String name) async {
    if (!_validateProfile(content, format)) {
      if (mounted) showPlusVpnMessage(tr('Invalid profile structure or WireGuard .conf file', 'ساختار پروفایل یا فایل WireGuard conf معتبر نیست'));
      return;
    }
    if (!mounted) return;
    // Re-importing identical content selects the existing saved profile.
    // Different content always gets its own record, even when filenames or
    // subscription names are identical.
    final normalizedLinks = _normalizeShareLinkSubscription(content);
    if (normalizedLinks != null) {
      format = normalizedLinks.split('\\n').length > 1 ? 'subscription' : 'links';
    }
    final existing = _savedProfiles.where((p) => p['content'] == content).firstOrNull;
    final baseName = name.trim().isEmpty ? tr('Imported profile', 'پروفایل واردشده') : name.trim();
    var uniqueName = existing?['name'] ?? baseName;
    if (existing == null) {
      var suffix = 2;
      while (_savedProfiles.any((p) => p['name'] == uniqueName)) {
        uniqueName = '$baseName ($suffix)';
        suffix++;
      }
    }
    _runtimeServerConfigs = [];
    setState(() {
      selectedProfile = uniqueName;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    await _persistProfile();
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  Future<void> _importProfileFromUrl() async {
    final urlController = TextEditingController();
    final nameController = TextEditingController();
    final input = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Import profile from URL', 'وارد کردن پروفایل از لینک')),
        content: SizedBox(width: 520, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: urlController, autofocus: true, keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: tr('Subscription or profile URL', 'لینک اشتراک یا پروفایل'), hintText: 'https://example.com/profile.yaml')),
          const SizedBox(height: 10),
          TextField(controller: nameController,
            decoration: InputDecoration(labelText: tr('Profile name (optional)', 'نام پروفایل (اختیاری)'))),
          const SizedBox(height: 8),
          Text(tr('Supports YAML, JSON, WireGuard .conf and sing-box proxy-link subscriptions.', 'لینک مستقیم متن YAML، JSON یا WireGuard conf پشتیبانی می‌شود. اشتراک‌های لینک پروکسی مثل VLESS/VMess به موتور سازگار نیاز دارند.'),
            style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, {'url': urlController.text.trim(), 'name': nameController.text.trim()}),
            child: Text(tr('Download & import', 'دریافت و وارد کردن'))),
        ],
      ),
    );
    urlController.dispose();
    nameController.dispose();
    if (input == null || input['url']!.isEmpty || !mounted) return;
    final uri = Uri.tryParse(input['url']!);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.isEmpty) {
      showPlusVpnMessage(tr('Enter a valid HTTP or HTTPS URL', 'لینک HTTP یا HTTPS معتبر وارد کنید'));
      return;
    }
    showPlusVpnMessage(tr('Downloading profile…', 'در حال دریافت پروفایل…'));
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.userAgentHeader, 'PlusVPN/1.0');
      final response = await request.close().timeout(const Duration(seconds: 25));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = await response.fold<List<int>>([], (all, chunk) {
        all.addAll(chunk);
        if (all.length > 5 * 1024 * 1024) throw const FormatException('Profile exceeds 5 MB');
        return all;
      }).timeout(const Duration(seconds: 30));
      var content = utf8.decode(bytes, allowMalformed: false).trim();
      var format = _detectProfileFormat(content, extension: uri.pathSegments.isEmpty
          ? null : uri.pathSegments.last.split('.').last);
      if (!_validateProfile(content, format)) {
        try {
          final decodedBytes = base64.decode(content.replaceAll(RegExp(r'\s+'), ''));
          final decodedContent = utf8.decode(decodedBytes).trim();
          final decodedFormat = decodedContent.startsWith('[Interface]') ? 'conf'
              : decodedContent.startsWith('{') ? 'json' : 'yaml';
          if (_validateProfile(decodedContent, decodedFormat)) {
            content = decodedContent;
            format = decodedFormat;
          }
        } catch (_) {}
      }
      if (!_validateProfile(content, format)) {
        throw const FormatException('Downloaded content is not a supported profile');
      }
      final profileName = input['name']!.isNotEmpty ? input['name']!
          : (uri.pathSegments.isNotEmpty && uri.pathSegments.last.isNotEmpty
              ? uri.pathSegments.last : tr('Downloaded profile', 'پروفایل دریافت‌شده'));
      await _importProfileContent(content, format, profileName);
    } catch (error) {
      _recordLog('ERROR', 'URL profile import failed: $error');
      if (mounted) showPlusVpnMessage(tr('Download failed or URL content is not a supported YAML, JSON or WireGuard profile', 'دریافت ناموفق بود یا محتوای لینک پروفایل YAML، JSON یا WireGuard معتبر نیست'));
    } finally {
      client?.close(force: true);
    }
  }

  Future<void> importProfile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json', 'conf', 'txt'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (mounted) showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }
    final extension = (file.extension ?? '').toLowerCase();
    final format = _detectProfileFormat(utf8.decode(bytes, allowMalformed: true), extension: extension);
    try {
      await _importProfileContent(utf8.decode(bytes), format, file.name);
    } catch (_) {
      if (mounted) showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
    }
  }

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final content = data?.text?.trim();
    if (content == null || content.isEmpty) {
      if (mounted) showPlusVpnMessage(tr('Clipboard is empty', 'محتوای کلیپ‌بورد خالی است'));
      return;
    }
    final format = _detectProfileFormat(content);
    await _importProfileContent(content, format, tr('Clipboard profile', 'پروفایل کلیپ‌بورد'));
  }

  Future<void> _pasteProfileContent() async {
    final controller = TextEditingController();
    final content = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')),
        content: SizedBox(width: 520, child: TextField(
          controller: controller, minLines: 8, maxLines: 16, autofocus: true,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(hintText: tr('Paste YAML, JSON or WireGuard .conf here', 'محتوای YAML، JSON یا WireGuard conf را اینجا بچسبانید')),
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text(tr('Import', 'وارد کردن'))),
        ],
      ),
    );
    controller.dispose();
    if (content == null || content.trim().isEmpty) return;
    final text = content.trim();
    final format = _detectProfileFormat(text);
    await _importProfileContent(text, format, tr('Pasted profile', 'پروفایل چسبانده‌شده'));
  }

  Future<void> _showAddProfileOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Add profile', 'افزودن پروفایل'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          ListTile(leading: const Icon(Icons.folder_open, color: Color(0xFF526DDB)), title: Text(tr('Choose file from device', 'انتخاب فایل از گوشی')), subtitle: Text(tr('YAML, JSON, WireGuard or proxy-link subscriptions', 'YAML، JSON، WireGuard یا اشتراک لینک پروکسی')), onTap: () { Navigator.pop(ctx); importProfile(); }),
          ListTile(leading: const Icon(Icons.content_paste, color: Color(0xFF526DDB)), title: Text(tr('Import from clipboard', 'وارد کردن از کلیپ‌بورد')), subtitle: Text(tr('Copy a profile text, then import it', 'متن پروفایل را کپی و وارد کنید')), onTap: () { Navigator.pop(ctx); _importFromClipboard(); }),
          ListTile(leading: const Icon(Icons.link, color: Color(0xFF526DDB)), title: Text(tr('Import from URL', 'وارد کردن از لینک')), subtitle: Text(tr('Download profile or subscription file', 'دریافت فایل پروفایل یا اشتراک')), onTap: () { Navigator.pop(ctx); _importProfileFromUrl(); }),
          ListTile(leading: const Icon(Icons.edit_note, color: Color(0xFF526DDB)), title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')), subtitle: Text(tr('Paste YAML, JSON, WireGuard or proxy links manually', 'چسباندن دستی YAML، JSON، WireGuard یا لینک پروکسی')), onTap: () { Navigator.pop(ctx); _pasteProfileContent(); }),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(
      body: SafeArea(child: ListView(padding: EdgeInsets.all(_activeTab == 0 ? 13 : 18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, child: Text(persian ? 'English' : 'فارسی'))),
      dashboardPanel(SizedBox(height: 210, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          pill(
            tr(
              !_tunnelStateKnown ? 'Checking' : connected ? 'Connected' : 'Disconnected',
              !_tunnelStateKnown ? 'در حال بررسی' : connected ? 'متصل' : 'قطع',
            ),
            color: !_tunnelStateKnown
                ? const Color(0xFFE8A23A)
                : connected ? const Color(0xFF16A765) : const Color(0xFF8A94A6),
          ),
          const SizedBox(width: 8),
          pill(tr('Home','خانه')),
          const Spacer(),
          Text(tr('IP unavailable', 'آی‌پی در دسترس نیست'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.blueGrey)),
        ])),
        Positioned(left: 105, top: 88, child: Opacity(
          opacity: .43,
          child: CountryFlag(emoji: _flagEmoji(_selectedCountryCode), width: 190, height: 72),
        )),
        Positioned(left: 30, top: 96, child: IgnorePointer(child: AnimatedOpacity(
          opacity: connected ? 1 : 0,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut,
          child: const PlusVpnMark(size: 70),
        ))),
        Positioned(left: 30, top: 166, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Run time','زمان اجرا')), Text(_formatSessionDuration(_liveStats?.duration), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
        ])),
        Positioned(right: 8, top: 28, child: Column(children: [
          AnimatedBuilder(
            animation: _powerPulseController,
            builder: (context, _) {
              final pulseActive = _powerPulseController.isAnimating;
              final wave = pulseActive
                  ? math.sin(_powerPulseController.value * math.pi * 8)
                  : 0.0;
              final stateColor = const Color(0xFFED1945);
              final outer = stateColor.withOpacity(connected ? .20 : .16);
              final middle = stateColor.withOpacity(connected ? .30 : .25);
              final inner = stateColor.withOpacity(connected ? .43 : .36);
              return SizedBox(
                width: 124,
                height: 124,
                child: Stack(alignment: Alignment.center, children: [
                  // The broad halo gently expands/contracts; the smaller shaded rings
                  // follow at reduced amplitude to keep the pulse soft and layered.
                  Transform.scale(scale: 1.0 + wave * .055, child: Container(
                    width: 120, height: 120,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: outer),
                  )),
                  Transform.scale(scale: 1.0 + wave * .032, child: Container(
                    width: 104, height: 104,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: middle),
                  )),
                  Transform.scale(scale: 1.0 + wave * .018, child: Container(
                    width: 88, height: 88,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: inner),
                  )),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: (_tunnelRequestInProgress || !_tunnelStateKnown) ? null : () {
                        _powerPulseController.forward(from: 0);
                        _toggleTunnel();
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeInOut,
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFFED1945),
                          boxShadow: [BoxShadow(
                            color: stateColor.withOpacity(connected ? .34 : .24),
                            blurRadius: connected ? 24 : 17,
                            spreadRadius: connected ? 5 : 2,
                          )],
                        ),
                        child: _tunnelRequestInProgress
                            ? Icon(Icons.more_horiz, color: Colors.white, size: 34)
                            : SizedBox(
                                width: 42,
                                height: 42,
                                child: Stack(alignment: Alignment.center, children: [
                                  Container(width: 42, height: 12, color: Colors.white),
                                  Container(width: 12, height: 42, color: Colors.white),
                                ]),
                        ),
                      ),
                    ),
                  ),
                ]),
              );
            },
          ),
          const SizedBox(height: 3),
          Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      if (_savedProfiles.isNotEmpty) ...[
        const SizedBox(height: 7),
        dashboardPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.folder_copy_outlined, tr('Manual profiles & configs', 'پروفایل‌ها و کانفیگ‌های دستی'))),
            Text('${_savedProfiles.length}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 6),
          Text(tr('Tap a saved profile to load its complete server list below. Then tap a server row to select it; connect to activate, or tap while connected to switch if the engine supports it.', 'برای بارگذاری همه سرورهای هر پروفایل، روی آن بزنید. سپس ردیف سرور را انتخاب کنید؛ برای فعال‌سازی وصل شوید یا هنگام اتصال، در صورت پشتیبانی موتور، روی سرور بزنید تا تغییر کند.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          const SizedBox(height: 6),
          for (final profile in _savedProfiles)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () { if (profile['content'] != _profileContent) _switchSavedProfile(profile); },
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                decoration: BoxDecoration(color: profile['content'] == _profileContent ? const Color(0xFFE9ECFF) : const Color(0xFFF9FAFF), borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Icon(profile['content'] == _profileContent ? Icons.radio_button_checked : Icons.insert_drive_file_outlined, color: profile['content'] == _profileContent ? const Color(0xFF526DDB) : Colors.blueGrey, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(profile['name'] ?? tr('Manual profile', 'پروفایل دستی'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                  Text((profile['format'] ?? '').toUpperCase(), style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                  if (profile['content'] == _profileContent) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.check_circle, color: Color(0xFF16A765), size: 16)),
                ]),
              ),
            ),
          const SizedBox(height: 3),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () => setState(() => _activeTab = 2), icon: const Icon(Icons.manage_accounts_outlined, size: 16), label: Text(tr('Manage all profiles', 'مدیریت همه پروفایل‌ها'))),
        ])),
      ],
      if (_configurations.isNotEmpty) ...[
        const SizedBox(height: 7),
        dashboardPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.dns_outlined, tr('Proxies', 'پروکسی‌ها'))),
            IconButton(tooltip: tr('Quick proxy access', 'دسترسی سریع پروکسی‌ها'), onPressed: () => _showDashboardQuickSheet(profiles: false), icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFF526DDB))),
            Text('${_configurations.length} ${tr('available', 'موجود')}',
              style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F5FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(children: [
              CountryFlag(emoji: _flagEmoji(_dashboardConfigurationIndex >= 0 ? _configurations[_dashboardConfigurationIndex]['country'] : null), width: 32, height: 21),
              const SizedBox(width: 7),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_dashboardConfigurationIndex >= 0 ? _configurations[_dashboardConfigurationIndex]['name']! : tr('No active proxy', 'پروکسی فعالی نیست'),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                Text(connected ? tr('Active proxy', 'پروکسی فعال') : tr('Selected proxy', 'پروکسی انتخاب‌شده'),
                  style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
              ])),
              pill(_dashboardConfigurationIndex >= 0 ? (_configurations[_dashboardConfigurationIndex]['ping'] ?? '— ms') : '— ms'),
              const SizedBox(width: 6),
              Icon(connected && _dashboardConfigurationIndex >= 0 ? Icons.check_circle : Icons.radio_button_unchecked, color: connected && _dashboardConfigurationIndex >= 0 ? const Color(0xFF16A765) : const Color(0xFF526DDB), size: 20),
            ]),
          ),
          const SizedBox(height: 7),
          // Show every imported endpoint in the dashboard list, including the
          // currently selected or connected one. Selection/connection status is
          // represented by the trailing icon instead of hiding that row.
          for (var i = 0; i < _configurations.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _selectConfiguration(i),
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 1),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(children: [
                  CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 30, height: 20),
                  const SizedBox(width: 7),
                  Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                  Text(_configurations[i]['ping'] ?? '— ms', style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                  const SizedBox(width: 5),
                  Icon(
                    connected && i == _activeConfigurationIndex
                        ? Icons.check_circle
                        : i == _selectedConfigurationIndex
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                    color: connected && i == _activeConfigurationIndex
                        ? const Color(0xFF16A765)
                        : i == _selectedConfigurationIndex
                            ? const Color(0xFF526DDB)
                            : Colors.blueGrey,
                    size: 16,
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: () => setState(() => _activeTab = 1),
            icon: const Icon(Icons.arrow_forward, size: 17),
            label: Text(tr('Manage proxies', 'مدیریت پروکسی‌ها')),
          )),
        ])),
      ],

      ] else if (_activeTab == 1) ...[
        _proxiesTab(),
      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else if (_activeTab == 3) ...[
        _toolsTab(),
      ] else ...[
        _vpnHubTab(),
      ],
    ])),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 7),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(.07),
                  blurRadius: 14,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
              nav(Icons.language, tr('Proxies','پروکسی‌ها'), 1),
              nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
              nav(Icons.work, tr('Tools','ابزارها'), 3),
              nav(Icons.hub_outlined, tr('VPN Hub','مرکز سرویس‌ها'), 4),
            ]),
          ),
        ),
      ),
    ),
  );

  Future<void> _openExternal(String url) async {
    final uri = Uri.parse(url);
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
        showPlusVpnMessage(tr('Could not open the link', 'باز کردن لینک ممکن نشد'));
      }
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not open link: $error', 'باز کردن لینک ناموفق بود: $error'));
    }
  }

  Widget _vpnHubTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.hub_outlined, tr('VPN Hub', 'مرکز موتورهای VPN'),
      tr('Multi-engine protocol hub · real capability status', 'مرکز چندموتوره پروتکل‌ها · وضعیت واقعی قابلیت‌ها')),
    const SizedBox(height: 16),
    _vpnHubEngineCatalog(),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.cloud_outlined, color: Color(0xFF526DDB), size: 27)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Cloudflare WARP', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text(tr('Service integration / sing-box profile', 'یکپارچه‌سازی سرویس / پروفایل sing-box'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
      ]),
      const SizedBox(height: 12),
      Text(tr('Native WARP account registration and a dedicated MASQUE engine are not implemented. WARP may run only when a valid compatible sing-box profile is imported and supported by the active core.', 'ثبت خودکار حساب WARP و موتور اختصاصی MASQUE پیاده‌سازی نشده است. WARP فقط در صورت واردکردن پروفایل معتبر و سازگار sing-box و پشتیبانی هسته قابل اجراست.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.file_upload_outlined),
          label: Text(tr('Import WARP config', 'وارد کردن کانفیگ WARP')))),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton.icon(onPressed: () => _openExternal('https://one.one.one.one/'),
          icon: const Icon(Icons.open_in_new), label: Text(tr('Official WARP', 'WARP رسمی')))),
      ]),
    ])),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFF9E3E7), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.shield_outlined, color: Color(0xFFED1844), size: 27)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Mozilla VPN', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text(tr('External official service · not a PlusVPN engine', 'سرویس رسمی خارجی · موتور داخلی PlusVPN نیست'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
      ]),
      const SizedBox(height: 12),
      Text(tr('Mozilla VPN requires its own account and app. Android allows one system VPN tunnel at a time; it cannot run simultaneously with PlusVPN’s sing-box tunnel. This entry is an external service shortcut, not an internal protocol adapter.', 'Mozilla VPN حساب و اپ رسمی خودش را می‌خواهد. اندروید هم‌زمان فقط یک تونل VPN سیستمی دارد و کنار sing-box PlusVPN اجرا نمی‌شود. این مورد میانبر سرویس خارجی است، نه آداپتور پروتکل داخلی.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, child: FilledButton.icon(
        onPressed: () => _openExternal('https://play.google.com/store/apps/details?id=org.mozilla.firefox.vpn'),
        icon: const Icon(Icons.shop_outlined), label: Text(tr('Get Mozilla VPN', 'دریافت Mozilla VPN')))),
    ])),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(Icons.public, tr('Firefox VPN', 'Firefox VPN')),
      const SizedBox(height: 8),
      Text(tr('Firefox browser-level VPN/proxy functionality is distinct from Mozilla VPN device-wide service. No native Firefox browser tunnel control or full-device engine is currently integrated here.', 'قابلیت VPN/پروکسی در سطح مرورگر Firefox با سرویس تمام‌دستگاهی Mozilla VPN متفاوت است. کنترل تونل مرورگر یا موتور تمام‌دستگاهی Firefox در این برنامه یکپارچه نشده است.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 10),
      OutlinedButton.icon(onPressed: () => _openExternal('https://www.mozilla.org/firefox/'),
        icon: const Icon(Icons.open_in_new), label: Text(tr('Firefox official site', 'وب‌سایت رسمی Firefox'))),
    ])),
    const SizedBox(height: 10),
    Text(tr('Protocol recognition, valid configuration, engine availability, and a real connected tunnel are separate states. Hub never marks an adapter-required protocol as connected.', 'شناسایی پروتکل، کانفیگ معتبر، آماده‌بودن موتور و تونل واقعاً متصل چهار وضعیت جدا هستند. Hub پروتکل نیازمند آداپتور را متصل نمایش نمی‌دهد.'),
      style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
  ]);

  Widget _vpnHubEngineCatalog() {
    final catalog = <({String name, String detail, bool ready, String protocol})>[
      (name: 'sing-box', detail: tr('Integrated engine · JSON/YAML profiles', 'موتور یکپارچه · پروفایل JSON/YAML'), ready: true, protocol: 'sing-box'),
      (name: 'WireGuard', detail: tr('Recognized · native adapter/config bridge required', 'شناسایی می‌شود · آداپتور بومی/تبدیل کانفیگ لازم است'), ready: false, protocol: 'WireGuard'),
      (name: 'VMess / VLESS / Trojan / Shadowsocks', detail: tr('URI recognized · conversion and adapter validation required', 'URI شناسایی می‌شود · تبدیل و اعتبارسنجی آداپتور لازم است'), ready: false, protocol: 'Proxy URI'),
      (name: 'ShadowsocksR (SSR)', detail: tr('Import recognized · dedicated engine required', 'ورود شناسایی می‌شود · موتور اختصاصی لازم است'), ready: false, protocol: 'SSR'),
      (name: 'SSTP', detail: tr('Protocol recognized · native engine not integrated', 'پروتکل شناسایی می‌شود · موتور بومی یکپارچه نیست'), ready: false, protocol: 'SSTP'),
      (name: 'SoftEther VPN', detail: tr('Protocol recognized · native engine not integrated', 'پروتکل شناسایی می‌شود · موتور بومی یکپارچه نیست'), ready: false, protocol: 'SoftEther'),
      (name: 'L2TP / IPsec', detail: tr('Protocol recognized · Android engine/platform validation required', 'پروتکل شناسایی می‌شود · موتور و محدودیت‌های Android نیازمند بررسی است'), ready: false, protocol: 'L2TP/IPsec'),
      (name: 'Hysteria / Hysteria 2 / TUIC', detail: tr('URI recognized · core-version and conversion validation required', 'URI شناسایی می‌شود · نسخه هسته و تبدیل نیازمند اعتبارسنجی است'), ready: false, protocol: 'Modern proxy'),
    ];
    return panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(Icons.memory_outlined, tr('Engine registry & execution readiness', 'رجیستری موتور و آمادگی اجرا')),
      const SizedBox(height: 10),
      for (final engine in catalog) Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(engine.ready ? Icons.check_circle : Icons.build_circle_outlined, color: engine.ready ? const Color(0xFF16A765) : const Color(0xFFB7791F), size: 20),
          const SizedBox(width: 9),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(engine.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            Text(engine.detail, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          ])),
          Text(engine.ready ? tr('Integrated', 'یکپارچه') : tr('Adapter needed', 'آداپتور لازم'), style: TextStyle(fontSize: 10, color: engine.ready ? const Color(0xFF16A765) : const Color(0xFFB7791F))),
        ]),
      ),
      const Divider(height: 18),
      Text(tr('Import a profile to inspect/manage it. This catalog is a capability declaration, not a claim that every listed protocol has a working tunnel implementation.', 'برای بررسی و مدیریت، پروفایل وارد کنید. این فهرست وضعیت قابلیت‌ها را اعلام می‌کند و ادعای وجود تونل اجرایی برای همه پروتکل‌ها نیست.'),
        style: const TextStyle(fontSize: 11, color: Colors.blueGrey, height: 1.4)),
      const SizedBox(height: 10),
      SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: _showAddProfileOptions,
        icon: const Icon(Icons.file_upload_outlined), label: Text(tr('Import / inspect profile', 'وارد کردن و بررسی پروفایل')))),
    ]));
  }

  Widget _sectionHeader(IconData icon, String title, String subtitle) =>
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 44, height: 44,
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(14)),
        child: Icon(icon, color: Theme.of(context).colorScheme.primary)),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text(subtitle, style: const TextStyle(color: Colors.blueGrey, fontSize: 13)),
      ])),
    ]);

  Widget _emptyState(IconData icon, String title, String subtitle, {Widget? action}) =>
    panel(SizedBox(width: double.infinity, child: Column(children: [
      const SizedBox(height: 18),
      Container(width: 76, height: 76,
        decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
        child: Icon(icon, size: 36, color: const Color(0xFF526DDB))),
      const SizedBox(height: 14),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Colors.blueGrey)),
      if (action != null) ...[const SizedBox(height: 16), action],
      const SizedBox(height: 10),
    ])));

  Future<void> _showMozillaTestInfo() async {
    if (!hasProfile || _profileContent == null || _configurations.isEmpty) {
      showPlusVpnMessage(tr('Import a profile with proxy servers first', 'ابتدا پروفایلی شامل سرورهای پروکسی وارد کنید'));
      return;
    }
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (_runtimeServerConfigs.isEmpty) throw const FormatException('No supported proxy servers were imported.');
      if (mounted) setState(() {
        for (final config in _configurations) { config['ping'] = tr('Testing…', 'در حال تست…'); }
      });
      var tested = 0;
      await for (final result in SingBox.instance.pingServers(
        _runtimeServerConfigs,
        concurrency: 4,
        timeout: const Duration(seconds: 8),
      )) {
        final index = _runtimeServerConfigs.indexWhere((server) => server.id == result.serverId);
        if (index >= 0 && index < _configurations.length && mounted) {
          setState(() => _configurations[index]['ping'] =
              result.success ? '${result.ping} ms' : tr('Failed', 'ناموفق'));
          tested++;
        }
      }
      if (mounted) showPlusVpnMessage(tr('Tested $tested proxy servers', '$tested سرور پروکسی آزمایش شد'));
    } catch (error) {
      _recordLog('ERROR', 'Proxy latency test failed: $error');
      if (mounted) showPlusVpnMessage(tr('Proxy test failed: $error', 'آزمایش پروکسی ناموفق بود: $error'));
    }
  }

  Future<void> _showMozillaLocations() async {
    if (_configurations.isEmpty) {
      showPlusVpnMessage(tr('Import a profile to see its servers', 'برای مشاهده سرورها ابتدا پروفایل وارد کنید'));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFFFF9F7),
      builder: (ctx) => SafeArea(child: SizedBox(
        height: MediaQuery.of(ctx).size.height * .72,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(18), child: Row(children: [
            Expanded(child: Text(tr('Imported proxy servers', 'سرورهای پروکسی واردشده'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
          ])),
          Expanded(child: ListView.separated(
            itemCount: _configurations.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, index) {
              final config = _configurations[index];
              return ListTile(
                leading: CountryFlag(emoji: _flagEmoji(config['country']), width: 42, height: 28),
                title: Text(config['name'] ?? "Server ${index + 1}"),
                subtitle: Text([
                  if (config['host'] != null) config['host']!,
                  if (config['port'] != null) ":${config['port']}",
                  config['ping'] ?? '— ms',
                ].join(' ')),
                trailing: index == _selectedConfigurationIndex
                    ? const Icon(Icons.check_circle, color: Color(0xFFED1844)) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _selectConfiguration(index);
                },
              );
            },
          )),
        ]),
      )),
    );
  }

  Widget _proxiesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.language, tr('Proxies', 'پروکسی‌ها'),
      tr('Your imported proxy endpoints', 'فهرست اتصال‌های پروکسی واردشده')),
    const SizedBox(height: 18),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFF9E3E7), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.public, color: Color(0xFFED1844), size: 26)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Imported proxy servers', 'سرورهای پروکسی واردشده'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          Text(tr('Your profile endpoints and server details', 'سرورها و جزئیات پروفایل واردشده'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
        Text(_flagEmoji(_selectedCountryCode), style: const TextStyle(fontSize: 27)),
      ]),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton.icon(onPressed: _showMozillaLocations, icon: const Icon(Icons.flag_outlined), label: Text(tr('Servers & details', 'سرورها و جزئیات')))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(onPressed: () => _showMozillaTestInfo(), icon: const Icon(Icons.network_ping), label: Text(tr('Test all servers', 'تست همه سرورها')))),
      ]),
      const SizedBox(height: 8),
      Text(tr('Server latency is measured by the sing-box engine. Select any imported server to make it active.', 'تأخیر سرورها با موتور sing-box سنجیده می‌شود. برای فعال‌کردن هر سرور آن را انتخاب کنید.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
    ])),
    const SizedBox(height: 16),
    panel(Row(children: [
      Expanded(child: _statTile(tr('Total proxies','تعداد پروکسی‌ها'), _configurations.length.toString(), Icons.dns_outlined)),
      const SizedBox(width: 10),
      Expanded(child: _statTile(tr('Selected','انتخاب‌شده'), _configurations.isEmpty ? '—' : (_selectedConfigurationIndex + 1).toString(), Icons.check_circle_outline)),
    ])),
    const SizedBox(height: 16),
    if (_configurations.isEmpty)
      _emptyState(Icons.public_off, tr('No proxies yet','هنوز پروکسی‌ای وجود ندارد'),
        tr('Import a YAML or JSON profile to see its proxy list here.', 'برای نمایش فهرست، یک پروفایل YAML یا JSON وارد کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.file_open),
          label: Text(tr('Import profile','وارد کردن پروفایل'))))
    else
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.dns_outlined, tr('Available configurations','کانفیگ‌های موجود')),
        const SizedBox(height: 8),
        TextField(
          onChanged: (value) => setState(() => _proxySearch = value),
          decoration: InputDecoration(
            hintText: tr('Search by name or country', 'جست‌وجو بر اساس نام یا کشور'),
            prefixIcon: const Icon(Icons.search, color: Color(0xFF526DDB)),
            suffixIcon: _proxySearch.isEmpty ? null : IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () => setState(() => _proxySearch = ''),
            ),
            filled: true,
            fillColor: const Color(0xFFF3F5FF),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          ),
        ),
        const SizedBox(height: 8),
        if (!_configurations.any((config) => config['name']!.toLowerCase().contains(_proxySearch.trim().toLowerCase()) || (config['country'] ?? '').toLowerCase().contains(_proxySearch.trim().toLowerCase())))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(child: Text(tr('No matching proxies', 'پروکسی مطابق جست‌وجو پیدا نشد'), style: const TextStyle(color: Colors.blueGrey))),
          ),
        Builder(builder: (context) {
          final query = _proxySearch.trim().toLowerCase();
          final visible = List<int>.generate(_configurations.length, (i) => i).where((i) =>
            _configurations[i]['name']!.toLowerCase().contains(query) ||
            (_configurations[i]['country'] ?? '').toLowerCase().contains(query)).toList();
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: visible.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: MediaQuery.sizeOf(context).width >= 600 ? 3 : 2,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: MediaQuery.sizeOf(context).width >= 600 ? 1.62 : 1.58,
            ),
            itemBuilder: (context, tile) {
              final i = visible[tile];
              final selected = i == _selectedConfigurationIndex;
              return InkWell(
                borderRadius: BorderRadius.circular(15),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFFF9E8EB) : const Color(0xFFF5E9EA),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: selected ? const Color(0xFFED1844) : const Color(0xFFDCC9CE)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                      if (selected) const Icon(Icons.check_circle, color: Color(0xFFED1844), size: 20),
                      PopupMenuButton<int>(
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 0, maxWidth: 224),
                        iconSize: 20, icon: const Icon(Icons.more_vert, color: Color(0xFF5B4147)),
                        onSelected: (action) => _handleConfigurationAction(i, action),
                        itemBuilder: (context) => [
                          _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
                          _profileMenuItem(1, Icons.qr_code, 'اشتراک با QR', 'Share via QR'),
                          _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
                          _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
                          _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
                          _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
                          const PopupMenuItem<int>(
                            enabled: false,
                            height: 1,
                            padding: EdgeInsets.zero,
                            child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844)),
                          ),
                        ],
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Text(_configurations[i]['country'] ?? tr('Country unknown', 'کشور نامشخص'),
                      style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
                    const Spacer(),
                    Row(children: [
                      Expanded(child: Text(tr('Ping', 'پینگ'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey))),
                      Text(_configurations[i]['ping'] ?? '— ms', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.blueGrey)),
                      IconButton(
                        tooltip: tr('Test ping', 'تست پینگ'),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                        icon: const Icon(Icons.bolt, color: Color(0xFFED1844), size: 20),
                        onPressed: () => _testConfigurationTcpPing(i),
                      ),
                    ]),
                  ]),
                ),
              );
            },
          );
        }),
      ])),
    const SizedBox(height: 16),
    panel(Row(children: [
      const Icon(Icons.info_outline, color: Colors.blueGrey),
      const SizedBox(width: 10),
      Expanded(child: Text(tr('Select a proxy before connecting, or switch servers instantly while the tunnel is running.',
        'پیش از اتصال سرور را انتخاب کنید؛ هنگام فعال‌بودن تونل نیز می‌توانید فوراً سرور را تغییر دهید.'),
        style: const TextStyle(fontSize: 12, color: Colors.blueGrey))),
    ])),
  ]);

  String _savedProfileFlag(Map<String, String> profile) {
    final content = profile['content'] ?? '';
    final format = profile['format'] ?? 'yaml';
    try {
      if (format == 'links' || format == 'subscription') {
        final links = _normalizeShareLinkSubscription(content);
        if (links != null) {
          for (final line in links.split('\n')) {
            final uri = Uri.tryParse(line.trim());
            final label = uri?.fragment.isNotEmpty == true ? Uri.decodeComponent(uri!.fragment) : (profile['name'] ?? '');
            final country = _countryFromConfigName(label);
            if (country != null) return _flagEmoji(country);
          }
        }
      } else if (format != 'conf') {
        final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
        final configs = _extractConfigurations(decoded);
        if (configs.isNotEmpty) {
          final country = configs.first['country'] ?? _countryFromConfigName(profile['name'] ?? '');
          return _flagEmoji(country);
        }
      }
    } catch (_) {}
    return _flagEmoji(_countryFromConfigName(profile['name'] ?? ''));
  }

  Future<void> _pingSavedProfile(Map<String, String> profile) async {
    final content = profile['content'];
    if (content == null || content.isEmpty || _savedProfilePingsInProgress.contains(content)) return;
    setState(() { _savedProfilePingsInProgress.add(content); _savedProfilePingResults[content] = tr('Testing…', 'در حال تست…'); });
    try {
      final servers = await SingBox.instance.importServerConfigs(content);
      if (servers.isEmpty) throw const FormatException('No supported proxy servers found.');
      var completed = 0;
      var online = 0;
      int? bestPing;
      await for (final result in SingBox.instance.pingServers(servers, concurrency: 4, timeout: const Duration(seconds: 8))) {
        completed++;
        if (result.success) {
          online++;
          if (bestPing == null || result.ping < bestPing) bestPing = result.ping;
        }
        if (mounted) setState(() => _savedProfilePingResults[content] = bestPing == null
            ? '${online}/${completed} ${tr('online', 'متصل')}'
            : '${bestPing} ms · ${online}/${completed}');
      }
      if (mounted) setState(() => _savedProfilePingResults[content] = online == 0
          ? tr('Failed', 'ناموفق') + ' · 0/${servers.length}'
          : '${bestPing} ms · ${online}/${servers.length}');
    } catch (error) {
      if (mounted) setState(() => _savedProfilePingResults[content] = tr('Ping failed', 'پینگ ناموفق'));
      _recordLog('WARNING', 'Saved profile ping failed: ' + error.toString());
    } finally {
      if (mounted) setState(() => _savedProfilePingsInProgress.remove(content));
    }
  }

  Future<void> _pingAllSavedProfiles() async {
    if (_pingingAllSavedProfiles || _savedProfiles.isEmpty) return;
    setState(() => _pingingAllSavedProfiles = true);
    try {
      for (final profile in List<Map<String, String>>.from(_savedProfiles)) {
        if (!mounted) return;
        await _pingSavedProfile(profile);
      }
      if (mounted) showPlusVpnMessage(tr('Ping completed for all saved profiles', 'پینگ همه پروفایل‌ها انجام شد'));
    } finally {
      if (mounted) setState(() => _pingingAllSavedProfiles = false);
    }
  }

  Future<void> _handleSavedProfileAction(Map<String, String> profile, int action) async {
    if (action == 5) { await _moveProfileToGroup(profile); return; }
    final active = profile['content'] == _profileContent;
    if (action == 9) {
      if (active) {
        await _handleProfileAction(9);
      } else {
        await _deleteSavedProfile(profile);
      }
      return;
    }
    if (!active) {
      if (connected) {
        showPlusVpnMessage(tr('Disconnect before using actions on another profile', 'برای اجرای عملیات روی پروفایل دیگر ابتدا اتصال را قطع کنید'));
        return;
      }
      await _switchSavedProfile(profile);
    }
    if (mounted) await _handleProfileAction(action);
  }
  Widget _savedProfilesPanel() => panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [
      Expanded(child: heading(Icons.folder_copy_outlined, tr('All saved profiles', 'همه پروفایل‌های ذخیره‌شده'))),
      OutlinedButton.icon(
        onPressed: _savedProfiles.isEmpty || _pingingAllSavedProfiles ? null : _pingAllSavedProfiles,
        icon: _pingingAllSavedProfiles ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_ping, size: 17),
        label: Text(tr('Ping all', 'پینگ همه')),
      ),
    ]),
    const SizedBox(height: 8),
    if (_savedProfiles.isEmpty)
      Text(tr('No manually saved profiles yet', 'هنوز پروفایل دستی ذخیره نشده است'), style: const TextStyle(color: Colors.blueGrey, fontSize: 12))
    else
      ..._savedProfiles.map((profile) {
        final content = profile['content'] ?? '';
        final active = content == _profileContent;
        final pingingThisProfile = _savedProfilePingsInProgress.contains(content);
        final busy = pingingThisProfile || _pingingAllSavedProfiles;
        final configs = _savedProfilePingResults[content] ?? tr('Not tested', 'تست نشده');
        return Container(
          margin: const EdgeInsets.only(top: 7),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
          decoration: BoxDecoration(color: active ? const Color(0xFFF0F3FF) : const Color(0xFFF7F8FB), borderRadius: BorderRadius.circular(13), border: Border.all(color: active ? const Color(0xFF526DDB) : const Color(0xFFE7EAF0))),
          child: Row(children: [
            CountryFlag(emoji: _savedProfileFlag(profile), width: 35, height: 24),
            const SizedBox(width: 9),
            Expanded(child: InkWell(
              onTap: active || connected ? null : () => _switchSavedProfile(profile),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(profile['name'] ?? tr('Saved profile', 'پروفایل ذخیره‌شده'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text('${profile['group'] == null ? '' : '${profile['group']} · '}${profile['format'] == 'subscription' ? tr('Subscription · Multiple servers', 'اشتراک · چند سرور') : profile['format'] == 'links' ? tr('Single proxy config', 'کانفیگ تکی پروکسی') : profile['format'] == 'conf' ? 'WireGuard' : profile['format'] == 'json' ? 'sing-box JSON' : 'YAML'}  •  $configs', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
              ]),
            )),
            if (active) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.check_circle, color: Color(0xFF16A765), size: 17)),
            IconButton(
              tooltip: tr('Ping this profile', 'پینگ این پروفایل'),
              visualDensity: VisualDensity.compact,
              onPressed: busy ? null : () => _pingSavedProfile(profile),
              icon: pingingThisProfile ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_ping, size: 19, color: Color(0xFF526DDB)),
            ),
            PopupMenuButton<int>(
              tooltip: tr('Profile actions', 'عملیات پروفایل'),
              constraints: const BoxConstraints(minWidth: 0, maxWidth: 230),
              onSelected: (action) => _handleSavedProfileAction(profile, action),
              itemBuilder: (_) => [
                _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
                _profileMenuItem(1, Icons.qr_code, 'اشتراک‌گذاری از طریق QR', 'Share via QR'),
                _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
                _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
                _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
                _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to Group'),
                _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
                _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
                _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
                const PopupMenuItem<int>(enabled: false, height: 1, padding: EdgeInsets.zero, child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844))),
                _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
              ],
              icon: const Icon(Icons.more_vert, size: 21),
            ),
          ]),
        );
      }),
  ]));

  Widget _profilesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [
      Expanded(child: Text('${_savedProfiles.length} ${tr('saved profiles', 'پروفایل ذخیره‌شده')}', style: const TextStyle(color: Colors.blueGrey))),
      FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.add, size: 18), label: Text(tr('Add', 'افزودن'))),
    ]),
    const SizedBox(height: 8),
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 12),
    _savedProfilesPanel(),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.add),
          label: Text(tr('Import profile','وارد کردن پروفایل'))))
    else ...[
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 48, height: 48,
            decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(15)),
            child: const Icon(Icons.insert_drive_file_outlined, color: Color(0xFF526DDB), size: 26)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(selectedProfile, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text(tr('Imported profile','پروفایل واردشده'), style: const TextStyle(color: Colors.blueGrey, fontSize: 12)),
          ])),
          profileMenu(),
        ]),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(child: _statTile(tr('Configurations','کانفیگ‌ها'), _configurations.length.toString(), Icons.dns_outlined)),
          const SizedBox(width: 10),
          Expanded(child: _statTile(tr('Format','فرمت'), _profileFormat.toUpperCase(), Icons.code)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: _editProfile, icon: const Icon(Icons.edit_outlined),
            label: Text(tr('Edit','ویرایش')))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(onPressed: _exportProfile, icon: const Icon(Icons.file_download_outlined),
            label: Text(tr('Export','خروجی')))),
        ]),
      ])),
      const SizedBox(height: 16),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.hub_outlined, tr('Proxy Group', 'گروه‌های پروکسی')),
        const SizedBox(height: 10),
        if (_extractProxyGroups(_profileContent!, _profileFormat).isEmpty)
          Text(tr('No proxy groups declared in this profile', 'در این پروفایل گروه پروکسی تعریف نشده است'),
            style: const TextStyle(color: Colors.blueGrey, fontSize: 12))
        else
          ..._extractProxyGroups(_profileContent!, _profileFormat).map((group) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFFF3F5FF), borderRadius: BorderRadius.circular(16)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.hub_outlined, color: Color(0xFF526DDB)),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(group['name']!, style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(group['type']!.toUpperCase(), style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                  if (group['members']!.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(group['members']!, style: const TextStyle(fontSize: 12), maxLines: 3, overflow: TextOverflow.ellipsis),
                  ],
                ])),
              ]),
            ),
          )),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.hub_outlined, tr('Active engine groups', 'گروه‌های فعال موتور')),
        const SizedBox(height: 8),
        if (!connected || _liveGroups.isEmpty)
          Text(tr('Live group selection appears after the sing-box tunnel starts.', 'انتخاب گروه زنده پس از راه‌اندازی تونل sing-box نمایش داده می‌شود.'),
            style: const TextStyle(fontSize: 12, color: Colors.blueGrey))
        else
          ..._liveGroups.map((group) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${group.tag} • ${group.type.toUpperCase()}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: group.items.map((item) =>
                ChoiceChip(
                  label: Text('${item.tag}${item.urlTestDelay == null ? '' : ' • ${item.urlTestDelay} ms'}'),
                  selected: group.selected == item.tag,
                  onSelected: group.selectable && connected ? (_) async {
                    try {
                      await SingBox.instance.selectOutbound(group.tag, item.tag);
                      _recordLog('INFO', 'Selected ${item.tag} in proxy group ${group.tag}');
                    } catch (error) {
                      _recordLog('ERROR', 'Proxy group selection failed: $error');
                      if (mounted) showPlusVpnMessage(error.toString());
                    }
                  } : null,
                )).toList()),
            ]),
          )),
      ])),
    ],
  ]);

  Future<void> _showDnsSettingsDialog() async {
    if (!SingBox.instance.isInitialized) {
      showPlusVpnMessage(tr('VPN core is not ready yet', 'هسته VPN هنوز آماده نیست'));
      return;
    }
    try {
      final rules = await SingBox.instance.getRoutingRules();
      final dnsController = TextEditingController(text: rules.dnsServers.join('; '));
      final proxyDomainsController = TextEditingController(text: rules.proxyDomains.join('; '));
      final bypassDomainsController = TextEditingController(text: rules.bypassDomains.join('; '));
      final bypassSubnetsController = TextEditingController(text: rules.bypassSubnets.join('; '));
      final proxySubnetsController = TextEditingController(text: rules.proxySubnets.join('; '));
      var blockAds = rules.blockAds;
      var bypassLan = rules.bypassLan;
      var mode = rules.mode;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(tr('DNS & Routing', 'DNS و مسیریابی')),
            content: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('DNS servers (separate with semicolons)', 'سرورهای DNS (با نقطه‌ویرگول جدا کنید)')),
                const SizedBox(height: 8),
                TextField(controller: dnsController, minLines: 2, maxLines: 4,
                  decoration: const InputDecoration(hintText: 'tls://1.1.1.1; https://dns.google/dns-query', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Domains always routed through VPN', 'دامنه‌هایی که همیشه از VPN عبور می‌کنند')),
                const SizedBox(height: 6),
                TextField(controller: proxyDomainsController, minLines: 1, maxLines: 3,
                  decoration: const InputDecoration(hintText: 'example.com; *.example.org', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Domains bypassing VPN', 'دامنه‌هایی که VPN را دور می‌زنند')),
                const SizedBox(height: 6),
                TextField(controller: bypassDomainsController, minLines: 1, maxLines: 3,
                  decoration: const InputDecoration(hintText: 'local.example; intranet.local', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Local subnets bypassing VPN', 'زیرشبکه‌های محلی خارج از VPN')),
                const SizedBox(height: 6),
                TextField(controller: bypassSubnetsController, minLines: 1, maxLines: 2,
                  decoration: const InputDecoration(hintText: '192.168.1.0/24; 10.0.0.0/8', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Subnets always routed through VPN', 'زیرشبکه‌هایی که همیشه از VPN عبور می‌کنند')),
                const SizedBox(height: 6),
                TextField(controller: proxySubnetsController, minLines: 1, maxLines: 2,
                  decoration: const InputDecoration(hintText: '203.0.113.0/24', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                DropdownButtonFormField<SingBoxRoutingMode>(
                  value: mode,
                  decoration: InputDecoration(labelText: tr('Routing mode', 'حالت مسیریابی')),
                  items: [
                    DropdownMenuItem(value: SingBoxRoutingMode.proxyAll, child: Text(tr('Proxy all by default', 'پروکسی برای همه به‌صورت پیش‌فرض'))),
                    DropdownMenuItem(value: SingBoxRoutingMode.proxyListed, child: Text(tr('Proxy listed domains only', 'فقط دامنه‌های فهرست‌شده از پروکسی'))),
                  ],
                  onChanged: (value) => setDialogState(() => mode = value ?? mode),
                ),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('Bypass local network', 'عبور مستقیم شبکه محلی')), value: bypassLan, onChanged: (v) => setDialogState(() => bypassLan = v)),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('Block ads with engine rules', 'مسدودسازی تبلیغات با قوانین موتور')), value: blockAds, onChanged: (v) => setDialogState(() => blockAds = v)),
              ],
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'لغو'))),
              FilledButton(onPressed: () async {
                List<String> splitValues(String value) => value
                    .split(RegExp(r'[;,\r\n]+'))
                    .map((item) => item.trim())
                    .where((item) => item.isNotEmpty)
                    .toSet()
                    .toList();
                final servers = splitValues(dnsController.text);
                try {
                  await SingBox.instance.saveRoutingRules(rules.copyWith(
                    dnsServers: servers,
                    proxyDomains: splitValues(proxyDomainsController.text),
                    bypassDomains: splitValues(bypassDomainsController.text),
                    bypassSubnets: splitValues(bypassSubnetsController.text),
                    proxySubnets: splitValues(proxySubnetsController.text),
                    mode: mode,
                    bypassLan: bypassLan,
                    blockAds: blockAds,
                  ));
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  showPlusVpnMessage(tr('DNS and routing settings saved', 'تنظیمات DNS و مسیریابی ذخیره شد'));
                } catch (error) {
                  showPlusVpnMessage(tr('Could not save settings: ', 'ذخیره تنظیمات ممکن نشد: ') + error.toString());
                }
              }, child: Text(tr('Save', 'ذخیره'))),
            ],
          ),
        ),
      );
      dnsController.dispose();
      proxyDomainsController.dispose();
      bypassDomainsController.dispose();
      bypassSubnetsController.dispose();
      proxySubnetsController.dispose();
    } catch (error) {
      showPlusVpnMessage(tr('Could not load routing settings: ', 'بارگیری تنظیمات مسیریابی ممکن نشد: ') + error.toString());
    }
  }

  Widget _toolsTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.handyman_outlined, tr('Tools', 'ابزارها'),
      tr('Settings, diagnostics and network utilities', 'تنظیمات، عیب‌یابی و ابزارهای شبکه')),
    const SizedBox(height: 16),
    _toolsGroup(tr('Traffic & diagnostics', 'ترافیک و عیب‌یابی'), [
      _toolTile(Icons.receipt_long, tr('Logs', 'گزارش‌ها'), tr('All events, warnings and errors', 'همه رویدادها، هشدارها و خطاها'), _showLogsDialog),
      _toolTile(Icons.swap_vert, tr('Requests', 'درخواست‌ها'), tr('Inspect active and recent network connections', 'مشاهده اتصال‌های فعال و اخیر شبکه'), _showConnectionsDialog),
      _toolTile(Icons.memory, tr('Resources', 'منابع'), tr('Refresh routing rule-sets and inspect update results', 'به‌روزرسانی منابع قوانین مسیریابی و مشاهده نتیجه'), _refreshRuleResources),
      _toolTile(Icons.pie_chart_outline, tr('Traffic usage', 'مصرف ترافیک'), tr('Live upload, download and session totals', 'آمار زنده ارسال، دریافت و مصرف نشست'), _showTrafficUsageDialog),
    ]),
    _toolsGroup(tr('Dashboard extras', 'امکانات تکمیلی داشبورد'), [
      _toolTile(Icons.description_outlined, tr('Profile & import', 'پروفایل و واردکردن'), tr('Current profile, profile actions and configuration counts', 'پروفایل فعلی، عملیات پروفایل و تعداد کانفیگ‌ها'), () => _showDashboardQuickSheet(profiles: true)),
      _toolTile(Icons.speed, tr('Network speed', 'سرعت شبکه'), tr('Live upload and download graphs and totals', 'نمودار زنده و مجموع ارسال و دریافت'), _showTrafficUsageDialog),
      _toolTile(Icons.alt_route, tr('Outbound mode', 'حالت خروجی'), tr('Rule, Global or Direct mode', 'حالت قوانین، جهانی یا مستقیم'), () => showDialog<void>(context: context, builder: (ctx) => AlertDialog(title: Text(tr('Outbound mode', 'حالت خروجی')), content: Column(mainAxisSize: MainAxisSize.min, children: [ListTile(title: Text(tr('Rule', 'قوانین')), onTap: () { Navigator.pop(ctx); _setClashMode('Rule'); }), ListTile(title: Text(tr('Global', 'جهانی')), onTap: () { Navigator.pop(ctx); _setClashMode('Global'); }), ListTile(title: Text(tr('Direct', 'مستقیم')), onTap: () { Navigator.pop(ctx); _setClashMode('Direct'); })])))),
    ]),
    _toolsGroup(tr('Core', 'هسته شبکه'), [
      _toolTile(Icons.vpn_key, tr('Network', 'شبکه'), tr('Engine version and Android VPN system options', 'نسخه موتور و گزینه‌های سیستمی VPN اندروید'), _showNetworkSettingsDialog),
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), _showDnsSettingsDialog),
      _toolTile(Icons.admin_panel_settings, tr('Access control', 'کنترل دسترسی'), tr('Choose Android apps routed through the VPN', 'انتخاب برنامه‌های اندرویدی عبوری از VPN'), _showAppAccessControlDialog),
          ]),
    _toolsGroup(tr('Settings', 'تنظیمات'), [
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
            _toolTile(Icons.backup_outlined, tr('Backup and restore', 'پشتیبان‌گیری و بازیابی'), tr('Export or restore profiles, language and routing rules', 'خروجی و بازیابی پروفایل‌ها، زبان و قوانین مسیریابی'), _showBackupRestoreDialog),
      _toolTile(Icons.palette_outlined, tr('Color palette', 'ترکیب رنگ'), tr('Cold, warm or mixed colors', 'رنگ‌های سرد، گرم یا ترکیبی'), _showAppearanceSettingsDialog, trailing: Text(_paletteLabel(), style: const TextStyle(fontWeight: FontWeight.w700))),
      _toolTile(Icons.dark_mode_outlined, tr('Appearance mode', 'حالت نمایش'), tr('Light, dark or follow system', 'روشن، تاریک یا مطابق سیستم'), _showAppearanceSettingsDialog, trailing: Text(_themeModeLabel(), style: const TextStyle(fontWeight: FontWeight.w700))),
      _toolTile(Icons.settings_outlined, tr('General', 'عمومی'), tr('Notification permission and system VPN preferences', 'مجوز اعلان و تنظیمات سیستمی VPN'), _showGeneralSettingsDialog),
            _toolTile(Icons.developer_mode, tr('Developer mode', 'حالت توسعه‌دهنده'), tr('Core version, platform details and generated config status', 'نسخه هسته، اطلاعات پلتفرم و وضعیت پیکربندی'), _showDeveloperInfoDialog),
    ]),
    _toolsGroup(tr('Other', 'سایر'), [
      _toolTile(Icons.gavel, tr('Disclaimer', 'سلب مسئولیت'), tr('Privacy, security and usage notice', 'اطلاعیه حریم خصوصی، امنیت و استفاده'), () => _showToolDetails('Disclaimer', 'سلب مسئولیت', 'PlusVPN is a client interface in development. VPN protection depends on a working native tunnel; do not assume traffic is protected while the engine is unavailable.', 'PlusVPN در حال توسعه است. حفاظت VPN به تونل بومی فعال وابسته است؛ تا زمان در دسترس نبودن موتور، ترافیک را محافظت‌شده فرض نکنید.')),
      _toolTile(Icons.info_outline, tr('About', 'درباره'), tr('Version and project status', 'نسخه و وضعیت پروژه'), () => _showToolDetails('About PlusVPN', 'درباره PlusVPN', 'PlusVPN Flutter client using the sing-box engine for VPN connectivity, routing, proxy groups, traffic statistics and diagnostics.', 'کلاینت Flutter پروژه PlusVPN با موتور sing-box برای اتصال VPN، مسیریابی، گروه‌های پروکسی، آمار ترافیک و عیب‌یابی.')),
    ]),
  ]);

  String _paletteLabel() {
    final value = appPaletteNotifier.value;
    return value == 'rose' ? tr('Rose', 'رز') : value == 'warm' ? tr('Warm', 'گرم') : value == 'mixed' ? tr('Mixed', 'ترکیبی') : tr('Cold', 'سرد');
  }

  String _themeModeLabel() => switch (appThemeModeNotifier.value) {
    ThemeMode.light => tr('Light', 'روشن'),
    ThemeMode.dark => tr('Dark', 'تاریک'),
    _ => tr('System', 'سیستم'),
  };

  Future<void> _showAppearanceSettingsDialog() async {
    var palette = appPaletteNotifier.value;
    var mode = appThemeModeNotifier.value;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(tr('Appearance', 'ظاهر برنامه')),
          content: SizedBox(
            width: 340,
            child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Color combination', 'ترکیب رنگ'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'harmony',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Harmonized — cool, warm and neutral', 'هماهنگ — سرد، گرم و خنثی')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFF153B46), Color(0xFFD9C9B9), Color(0xFF4B91B8), Color(0xFF142F45), Color(0xFFE16B72)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'ocean',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Ocean — selected palette', 'اقیانوسی — پالت انتخابی شما')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFF07333D), Color(0xFF7EB3CC), Color(0xFFB7D1E6), Color(0xFF418FA9), Color(0xFF9EAFC8)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'rose',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Rose — selected palette', 'رز — پالت انتخابی شما')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFFE91D44), Color(0xFFFAFAFA), Color(0xFF982E44), Color(0xFFF68CA7), Color(0xFFC3949D)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'cold',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Cold — blue, teal, violet', 'سرد — آبی، فیروزه‌ای، بنفش')),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'warm',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Warm — red, orange, amber', 'گرم — قرمز، نارنجی، کهربایی')),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'mixed',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Mixed — cool and warm', 'ترکیبی — سرد و گرم')),
                ),
                const Divider(height: 24),
                Text(tr('Display mode', 'حالت نمایش'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.light,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('White', 'سفید')),
                ),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.dark,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('Black', 'سیاه')),
                ),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.system,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('Auto', 'خودکار')),
                ),
              ],
            )),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'لغو'))),
            FilledButton(
              onPressed: () async {
                appPaletteNotifier.value = palette;
                appThemeModeNotifier.value = mode;
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('plusvpn.appearance.palette', palette);
                await prefs.setString('plusvpn.appearance.mode', mode == ThemeMode.light ? 'light' : mode == ThemeMode.dark ? 'dark' : 'system');
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) setState(() {});
              },
              child: Text(tr('Apply', 'اعمال')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolsGroup(String title, List<Widget> items) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(left: 12, bottom: 10), child: Text(title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF6B4E54)))),
      panel(Column(children: items)),
    ]),
  );

  void _showTrafficUsageDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => StreamBuilder<SingBoxConnectionStats>(
        stream: SingBox.instance.watchConnectionStats(),
        builder: (context, snapshot) {
          final stats = snapshot.data ?? _liveStats;
          return AlertDialog(
            title: Text(tr('Live traffic usage', 'مصرف زنده ترافیک')),
            content: SizedBox(
              width: 360,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _statTile(tr('Upload speed', 'سرعت ارسال'), _formatTrafficRate(stats?.uploadSpeed ?? 0), Icons.arrow_upward),
                const SizedBox(height: 8),
                _statTile(tr('Download speed', 'سرعت دریافت'), _formatTrafficRate(stats?.downloadSpeed ?? 0), Icons.arrow_downward),
                const SizedBox(height: 8),
                _statTile(tr('Uploaded total', 'مجموع ارسال'), _formatTrafficTotal(stats?.uploadTotal ?? 0), Icons.upload),
                const SizedBox(height: 8),
                _statTile(tr('Downloaded total', 'مجموع دریافت'), _formatTrafficTotal(stats?.downloadTotal ?? 0), Icons.download),
                const SizedBox(height: 8),
                _statTile(tr('Session duration', 'مدت نشست'), _formatSessionDuration(stats?.duration), Icons.timer_outlined),
                if (!connected) Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(tr('Connect to start live traffic measurement.', 'برای شروع اندازه‌گیری زنده ترافیک، VPN را وصل کنید.'),
                    style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                ),
              ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
          );
        },
      ),
    );
  }

  Future<void> _showNetworkSettingsDialog() async {
    try {
      final platform = await SingBox.instance.getPlatformVersion() ?? 'Unknown';
      final core = await SingBox.instance.getSingBoxVersion();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Network engine', 'هسته شبکه')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Platform: $platform'),
            const SizedBox(height: 6),
            Text('sing-box: $core'),
            const SizedBox(height: 12),
            Text(tr('DNS and routing rules are configured in the DNS section. Android always-on VPN and kill-switch options are managed by the system.', 'قوانین DNS و مسیریابی در بخش DNS تنظیم می‌شوند. گزینه‌های Always-on VPN و Kill Switch اندروید از تنظیمات سیستم مدیریت می‌شوند.')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            FilledButton(onPressed: () async {
              Navigator.pop(ctx);
              await SingBox.instance.openVpnSettings();
            }, child: Text(tr('System VPN settings', 'تنظیمات VPN سیستم'))),
          ],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not read network engine information: $error', 'خواندن اطلاعات هسته شبکه ممکن نشد: $error'));
    }
  }

  Future<void> _showDeveloperInfoDialog() async {
    try {
      final core = await SingBox.instance.getSingBoxVersion();
      final platform = await SingBox.instance.getPlatformVersion() ?? 'Unknown';
      final config = await SingBox.instance.getLastConfig();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Developer diagnostics', 'عیب‌یابی توسعه‌دهنده')),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('sing-box: $core'),
              Text('Platform: $platform'),
              Text('Tunnel initialized: ' + SingBox.instance.isInitialized.toString()),
              Text('Tunnel connected: ' + SingBox.instance.isConnected.toString()),
              Text('Last generated config: ' + (config == null ? 'not available' : config.length.toString() + ' characters')),
              const SizedBox(height: 10),
              Text(tr('Use Logs to inspect detailed engine and application events.', 'برای مشاهده جزئیات رویدادهای موتور و برنامه، بخش گزارش‌ها را باز کنید.')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            FilledButton(onPressed: () { Navigator.pop(ctx); _showLogsDialog(); },
              child: Text(tr('Open logs', 'مشاهده گزارش‌ها'))),
          ],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Developer diagnostics failed: $error', 'عیب‌یابی توسعه‌دهنده ناموفق بود: $error'));
    }
  }

  Future<void> _showGeneralSettingsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('General settings', 'تنظیمات عمومی')),
        content: Text(tr('Language is controlled by the Language setting. Notification permission and Android always-on VPN are managed through the system.', 'زبان از گزینه زبان تغییر می‌کند. مجوز اعلان و Always-on VPN اندروید از طریق سیستم مدیریت می‌شوند.')),
        actions: [
          TextButton(onPressed: () async {
            Navigator.pop(ctx);
            final granted = await SingBox.instance.requestNotificationPermission();
            if (mounted) showPlusVpnMessage(granted
                ? tr('Notification permission granted', 'مجوز اعلان داده شد')
                : tr('Notification permission was not granted', 'مجوز اعلان داده نشد'));
          }, child: Text(tr('Notification permission', 'مجوز اعلان'))),
          FilledButton(onPressed: () async {
            Navigator.pop(ctx);
            await SingBox.instance.openVpnSettings();
          }, child: Text(tr('System VPN settings', 'تنظیمات VPN سیستم'))),
        ],
      ),
    );
  }

  void _showConnectionsDialog() {
    if (!connected) {
      showPlusVpnMessage(tr('Connect the VPN to inspect live connections', 'برای مشاهده اتصال‌های زنده ابتدا VPN را وصل کنید'));
      return;
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => StreamBuilder<List<SingBoxConnection>>(
        stream: SingBox.instance.watchConnections(),
        builder: (context, snapshot) {
          final connections = snapshot.data ?? const <SingBoxConnection>[];
          return AlertDialog(
            title: Text(tr('Live connections', 'اتصال‌های زنده')),
            content: SizedBox(
              width: 480,
              height: 420,
              child: snapshot.hasError
                  ? Text(snapshot.error.toString())
                  : connections.isEmpty
                      ? Center(child: Text(tr('No connections reported by the core', 'موتور اتصالی گزارش نکرده است')))
                      : ListView.separated(
                          itemCount: connections.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) => ListTile(
                            dense: true,
                            leading: const Icon(Icons.swap_horiz, color: Color(0xFF526DDB)),
                            title: Text(connections[i].toString(), style: const TextStyle(fontSize: 11)),
                          ),
                        ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
          );
        },
      ),
    );
  }

  Future<void> _refreshRuleResources() async {
    try {
      showPlusVpnMessage(tr('Updating routing resources…', 'در حال به‌روزرسانی منابع مسیریابی…'));
      final statuses = await SingBox.instance.updateRuleSets(force: true);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Routing resources', 'منابع مسیریابی')),
          content: SizedBox(
            width: 440,
            height: 360,
            child: statuses.isEmpty
                ? Text(tr('No rule-set resources are configured in the current profile.', 'در پروفایل فعلی منبع rule-set تنظیم نشده است.'))
                : ListView.builder(
                    itemCount: statuses.length,
                    itemBuilder: (_, i) => ListTile(
                      leading: const Icon(Icons.storage),
                      title: Text(statuses[i].toString(), style: const TextStyle(fontSize: 12)),
                    ),
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Resource update failed: $error', 'به‌روزرسانی منابع ناموفق بود: $error'));
    }
  }

  static const MethodChannel _appRoutingChannel = MethodChannel('plusvpn/app_routing');
  static const String _appRoutingModeKey = 'plusvpn.app_routing.mode.v1';
  static const String _appRoutingPackagesKey = 'plusvpn.app_routing.packages.v1';

  Future<void> _showAppAccessControlDialog() async {
    if (!Platform.isAndroid) {
      showPlusVpnMessage(tr('Per-app VPN routing is available on Android only', 'مسیریابی برنامه‌ای فقط در اندروید در دسترس است'));
      return;
    }
    try {
      var showSystemApps = false;
      List<Map> installed = await _appRoutingChannel.invokeListMethod<Map>('getLaunchableApps', {'includeSystem': showSystemApps}) ?? [];
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getStringList(_appRoutingPackagesKey) ?? [];
      var bypassMode = preferences.getBool(_appRoutingModeKey) ?? false;
      final selected = saved.toSet();
      final searchController = TextEditingController();
      if (!mounted) { searchController.dispose(); return; }
      final result = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(tr('Split tunneling · Apps', 'اسپلیت تونل · برنامه‌ها')),
            content: SizedBox(
              width: MediaQuery.sizeOf(ctx).width >= 600 ? 560 : MediaQuery.sizeOf(ctx).width * .94,
              height: MediaQuery.sizeOf(ctx).height * .82,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Choose exactly which installed apps use or bypass the VPN. This is Android per-app routing; it does not change domain or IP routing rules.', 'دقیقاً تعیین کنید کدام برنامه‌های نصب‌شده از VPN عبور کنند یا آن را دور بزنند. این تنظیم مسیریابی برنامه‌ای اندروید است و قوانین دامنه/IP را تغییر نمی‌دهد.')),
                  const SizedBox(height: 12),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, label: Text(tr('Selected apps use VPN', 'فقط انتخاب‌شده‌ها از VPN'))),
                      ButtonSegment(value: true, label: Text(tr('Selected apps bypass VPN', 'انتخاب‌شده‌ها خارج از VPN'))),
                    ],
                    selected: {bypassMode},
                    onSelectionChanged: (value) => setDialogState(() => bypassMode = value.first),
                  ),
                  const SizedBox(height: 8),
                  Text(bypassMode
                    ? tr('All other apps use VPN. Checked apps connect directly.', 'همهٔ برنامه‌های دیگر از VPN عبور می‌کنند؛ برنامه‌های تیک‌خورده مستقیم وصل می‌شوند.')
                    : tr('Only checked apps use VPN. All other apps connect directly.', 'فقط برنامه‌های تیک‌خورده از VPN عبور می‌کنند؛ بقیه مستقیم وصل می‌شوند.'),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(tr('Show system apps', 'نمایش برنامه‌های سیستمی')),
                    subtitle: Text(tr('Include launchable Android system apps in this list', 'برنامه‌های سیستمی قابل اجرا را هم به فهرست اضافه کن')),
                    value: showSystemApps,
                    onChanged: (value) async {
                      showSystemApps = value;
                      final refreshed = await _appRoutingChannel.invokeListMethod<Map>('getLaunchableApps', {'includeSystem': value}) ?? [];
                      setDialogState(() {
                        installed = refreshed;
                        final visiblePackages = installed.map((a) => a['packageName'] as String).toSet();
                        selected.removeWhere((p) => !visiblePackages.contains(p));
                      });
                    },
                  ),
                  TextField(
                    controller: searchController,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: tr('Search app name or package', 'جستجوی نام برنامه یا شناسه بسته'),
                      suffixIcon: searchController.text.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () { searchController.clear(); setDialogState(() {}); }),
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    TextButton(onPressed: () => setDialogState(() => selected.addAll(installed.map((a) => a['packageName'] as String))), child: Text(tr('Select all', 'انتخاب همه'))),
                    TextButton(onPressed: () => setDialogState(selected.clear), child: Text(tr('Clear', 'پاک کردن انتخاب'))),
                    const Spacer(),
                    Text('${selected.length}/${installed.length}'),
                  ]),
                  const Divider(height: 1),
                  Expanded(child: Builder(builder: (_) {
                    final query = searchController.text.trim().toLowerCase();
                    final filteredApps = installed.where((app) {
                      final label = (app['label'] as String? ?? '').toLowerCase();
                      final packageName = (app['packageName'] as String? ?? '').toLowerCase();
                      return query.isEmpty || label.contains(query) || packageName.contains(query);
                    }).toList();
                    return ListView.builder(
                    itemCount: filteredApps.length,
                    itemBuilder: (_, i) {
                      final app = filteredApps[i];
                      final packageName = app['packageName'] as String;
                      final iconData = app['icon'] as String?;
                      return CheckboxListTile(
                        dense: true,
                        secondary: iconData != null && iconData.isNotEmpty
                            ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(base64Decode(iconData), width: 40, height: 40, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.apps)))
                            : const Icon(Icons.apps),
                        value: selected.contains(packageName),
                        title: Text(app['label'] as String? ?? packageName, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(packageName, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onChanged: (checked) => setDialogState(() {
                          if (checked == true) selected.add(packageName); else selected.remove(packageName);
                        }),
                      );
                    },
                  );
                  })),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'انصراف'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Apply', 'اعمال'))),
            ],
          ),
        ),
      );
      searchController.dispose();
      if (result == true) {
        final installedPackages = installed.map((a) => a['packageName'] as String).toSet();
        final selectedPackages = selected.intersection(installedPackages);
        final vpnPackages = bypassMode
            ? installedPackages.difference(selectedPackages).toList()
            : selectedPackages.toList();
        if (vpnPackages.isEmpty) {
          showPlusVpnMessage(tr('At least one app must remain routed through VPN; the engine treats an empty allow-list as all apps.', 'حداقل یک برنامه باید از VPN عبور کند؛ موتور فهرست خالی را به معنی همهٔ برنامه‌ها می‌گیرد.'));
          return;
        }
        await SingBox.instance.setProxyApps(vpnPackages);
        await preferences.setBool(_appRoutingModeKey, bypassMode);
        await preferences.setStringList(_appRoutingPackagesKey, selectedPackages.toList());
        if (mounted) showPlusVpnMessage(tr('Android split-tunneling rules applied', 'قوانین اسپلیت تونل اندروید اعمال شد'));
      }
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not load installed apps or apply routing: $error', 'دریافت برنامه‌ها یا اعمال مسیریابی ناموفق بود: $error'));
    }
  }

  Future<void> _exportFullBackup() async {
    try {
      final rules = await SingBox.instance.exportRoutingRules();
      final payload = jsonEncode({
        'format': 'plusvpn-backup',
        'version': 1,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'persian': persian,
        'selectedProfile': selectedProfile,
        'profiles': _savedProfiles,
        'routingRules': jsonDecode(rules),
      });
      final path = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export PlusVPN backup', 'خروجی پشتیبان PlusVPN'),
        fileName: 'plusvpn-backup.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: Uint8List.fromList(utf8.encode(payload)),
      );
      if (path != null && mounted) showPlusVpnMessage(tr('Backup exported successfully', 'پشتیبان با موفقیت خروجی گرفته شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Backup export failed: $error', 'خروجی پشتیبان ناموفق بود: $error'));
    }
  }

  Future<void> _restoreFullBackup() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowedExtensions: ['json'], withData: true,
    );
    if (picked == null || picked.files.isEmpty || picked.files.single.bytes == null) return;
    try {
      final decoded = jsonDecode(utf8.decode(picked.files.single.bytes!));
      if (decoded is! Map || decoded['format'] != 'plusvpn-backup' ||
          decoded['version'] != 1 || decoded['profiles'] is! List ||
          decoded['routingRules'] is! Map) {
        throw const FormatException('This is not a supported PlusVPN backup.');
      }
      final restoredProfiles = <Map<String, String>>[];
      for (final item in decoded['profiles'] as List) {
        if (item is! Map || item['name'] is! String || item['format'] is! String || item['content'] is! String) {
          throw const FormatException('A saved profile in the backup is malformed.');
        }
        final record = {
          'name': item['name'] as String,
          'format': item['format'] as String,
          'content': item['content'] as String,
        };
        if (!_validateProfile(record['content']!, record['format']!)) {
          throw const FormatException('Invalid profile in backup.');
        }
        restoredProfiles.add(record);
      }
      await SingBox.instance.importRoutingRules(jsonEncode(decoded['routingRules']));
      _savedProfiles
        ..clear()
        ..addAll(restoredProfiles);
      final preferredName = decoded['selectedProfile'] is String ? decoded['selectedProfile'] as String : null;
      final selected = _savedProfiles.where((p) => p['name'] == preferredName).firstOrNull ??
          (_savedProfiles.isNotEmpty ? _savedProfiles.first : null);
      _runtimeServerConfigs = [];
      _activeConfigurationIndex = -1;
      if (mounted) setState(() {
        persian = decoded['persian'] == true;
        selectedProfile = selected?['name'] ?? tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileFormat = selected?['format'] ?? 'yaml';
        _profileContent = selected?['content'];
        hasProfile = selected != null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
        if (selected != null) _refreshConfigurations(_profileContent!, _profileFormat);
      });
      await _persistProfile();
      await _persistLanguage();
      if (mounted) showPlusVpnMessage(tr('Backup restored successfully', 'بازیابی پشتیبان با موفقیت انجام شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Backup restore failed: $error', 'بازیابی پشتیبان ناموفق بود: $error'));
    }
  }

  void _showBackupRestoreDialog() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.file_upload_outlined), title: Text(tr('Export full backup', 'خروجی پشتیبان کامل')),
          subtitle: Text(tr('Profiles, language and routing rules', 'پروفایل‌ها، زبان و قوانین مسیریابی')),
          onTap: () { Navigator.pop(ctx); _exportFullBackup(); }),
        ListTile(leading: const Icon(Icons.file_download_outlined), title: Text(tr('Restore backup', 'بازیابی پشتیبان')),
          subtitle: Text(tr('Replace local profiles and routing settings', 'جایگزینی پروفایل‌ها و تنظیمات مسیریابی محلی')),
          onTap: () { Navigator.pop(ctx); _restoreFullBackup(); }),
      ])),
    );
  }

  void _showLogsDialog() {
    var filter = 0;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final entries = _runtimeLogs.where((e) =>
            filter == 0 ||
            (filter == 1 && e['level'] == 'ERROR') ||
            (filter == 2 && e['level'] == 'WARNING')).toList();
          return AlertDialog(
            title: Text(tr('Application logs', 'گزارش‌های برنامه')),
            content: SizedBox(
              width: 440,
              height: 390,
              child: Column(children: [
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(value: 0, label: Text(tr('All', 'همه')), icon: const Icon(Icons.list_alt)),
                    ButtonSegment(value: 1, label: Text(tr('Error', 'خطا')), icon: const Icon(Icons.error_outline)),
                    ButtonSegment(value: 2, label: Text(tr('Warning', 'هشدار')), icon: const Icon(Icons.warning_amber_outlined)),
                  ],
                  selected: {filter},
                  onSelectionChanged: (v) => setDialogState(() => filter = v.first),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: entries.isEmpty
                    ? Center(child: Text(tr('No matching logs yet', 'هنوز گزارشی مطابق فیلتر نیست')))
                    : ListView.separated(
                        itemCount: entries.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final e = entries[i];
                          final level = e['level'] ?? 'INFO';
                          final color = level == 'ERROR'
                            ? const Color(0xFFED1844)
                            : level == 'WARNING' ? const Color(0xFFE59A26) : const Color(0xFF526DDB);
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              level == 'ERROR' ? Icons.error_outline
                                : level == 'WARNING' ? Icons.warning_amber_outlined : Icons.info_outline,
                              color: color,
                            ),
                            title: Text(e['message'] ?? '', style: const TextStyle(fontSize: 12)),
                            subtitle: Text(e['time'] ?? '', style: const TextStyle(fontSize: 10)),
                          );
                        },
                      ),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: _exportLogs, child: Text(tr('Export TXT', 'خروجی TXT'))),
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            ],
          );
        },
      ),
    );
  }

  void _showToolDetails(String titleEn, String titleFa, String bodyEn, String bodyFa) {
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr(titleEn, titleFa)),
      content: SingleChildScrollView(child: Text(tr(bodyEn, bodyFa))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
    ));
  }

  Widget _statTile(String label, String value, IconData icon) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(18)),
    child: Row(children: [
      Icon(icon, color: Theme.of(context).colorScheme.primary, size: 21),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
      ])),
    ]),
  );

  Widget _toolTile(IconData icon, String title, String subtitle, VoidCallback action, {Widget? trailing}) =>
    ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      leading: Container(width: 42, height: 42,
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: Theme.of(context).colorScheme.primary)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget panel(Widget child) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(30),
      boxShadow: [BoxShadow(color: Colors.black.withOpacity(.05), blurRadius: 18, offset: const Offset(0,7))],
    ),
    child: child,
  );
  Widget dashboardPanel(Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border.all(
          color: scheme.outlineVariant.withOpacity(
            Theme.of(context).brightness == Brightness.dark ? .72 : .92,
          ),
          width: 1.25,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withOpacity(
              Theme.of(context).brightness == Brightness.dark ? .20 : .075,
            ),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }
  Widget pill(String text, {Color color = const Color(0xFFE9ECFF)}) => Container(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)), child: Text(text, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)));
  Widget heading(IconData icon, String text) => Row(children: [Icon(icon, size: 19), const SizedBox(width: 8), Text(text, style: const TextStyle(fontSize: 17, height: 1.1, fontWeight: FontWeight.w700))]);
  String _formatTrafficRate(num value) => value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(2)} MB/s' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB/s' : '${value.toStringAsFixed(0)} B/s';
  String _formatTrafficTotal(num value) => value >= 1024 * 1024 * 1024 ? '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB' : value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(1)} MB' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB' : '${value.toStringAsFixed(0)} B';
  Widget speedCard(IconData icon, String text, {bool red = false, String value = '0 B/s', String total = '0 B', List<double> samples = const []}) => Container(
    padding: const EdgeInsets.fromLTRB(9, 8, 9, 5),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      border: Border.all(
        color: Theme.of(context).colorScheme.outlineVariant.withOpacity(
          Theme.of(context).brightness == Brightness.dark ? .70 : .88,
        ),
        width: 1,
      ),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(fontSize: 20, height: 1.05, fontWeight: FontWeight.bold)),
      Text('Total $total', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      const SizedBox(height: 4),
      SizedBox(height: 22, width: double.infinity,
        child: CustomPaint(painter: TrafficSparklinePainter(
          color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB),
          samples: List<double>.of(samples),
        ))),
    ]),
  );
  Future<void> _setClashMode(String mode) async {
    if (!connected) {
      showPlusVpnMessage(tr('Connect the VPN before changing routing mode', 'برای تغییر حالت مسیریابی ابتدا VPN را وصل کنید'));
      return;
    }
    try {
      await SingBox.instance.setClashMode(mode);
      _recordLog('INFO', 'Routing mode changed to $mode');
    } catch (error) {
      _recordLog('ERROR', 'Could not change routing mode: $error');
      if (mounted) showPlusVpnMessage(tr('Could not change routing mode: $error', 'تغییر حالت مسیریابی ممکن نشد: $error'));
    }
  }

  Widget mode(String text, IconData icon, bool active, VoidCallback onTap) =>
    Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF526DDB) : const Color(0xFFF0F1FC),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(children: [
          Icon(icon, color: active ? Colors.white : Colors.indigo),
          Text(text, style: TextStyle(color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w600)),
        ]),
      ),
    ));

  String _formatSessionDuration(Duration? duration) {
    if (duration == null) return '—';
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }
  Widget count(String n, String label) => Column(children: [Text(n, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)), Text(label)]);
  Widget nav(IconData icon, String label, int index) {
    final active = _activeTab == index;
    const accent = Color(0xFF526DDB);
    const indicator = Color(0xFFE9ECFF);
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() => _activeTab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: BoxDecoration(
              color: active ? indicator : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: Tween<double>(begin: .88, end: 1).animate(animation), child: child),
                ),
                child: Icon(icon, key: ValueKey(active), size: 19,
                  color: active ? accent : Colors.blueGrey),
              ),
              const SizedBox(height: 2),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: active ? accent : Colors.blueGrey,
                  fontSize: 9.5, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
            ]),
          ),
        ),
      ),
    );
  }
}

class PlusVpnMark extends StatelessWidget {
  const PlusVpnMark({super.key, this.size = 64});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size, height: size,
    child: CustomPaint(painter: _PlusVpnMarkPainter()),
  );
}

class _PlusVpnMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final bounds = Offset.zero & Size(side, side);
    final background = Paint()..color = const Color(0xFFED1844);
    canvas.drawRect(bounds, background);

    final thickness = side * .146;
    final arm = side * .467;
    final left = (side - arm) / 2;
    final top = (side - arm) / 2;
    final shadow = Paint()
      ..color = Colors.black.withOpacity(.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
    final white = Paint()..color = Colors.white;
    final cross = Path()
      ..addRect(Rect.fromLTWH(left, top + (arm - thickness) / 2, arm, thickness))
      ..addRect(Rect.fromLTWH(left + (arm - thickness) / 2, top, thickness, arm));
    canvas.save();
    canvas.translate(side * .018, side * .022);
    canvas.drawPath(cross, shadow);
    canvas.restore();
    canvas.drawPath(cross, white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class CountryFlag extends StatelessWidget {
  const CountryFlag({super.key, required this.emoji, this.width = 48, this.height = 30});

  final String emoji;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: const Color(0xFFFFF8FA),
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: const Color(0x1F26324A)),
      boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 3, offset: Offset(0, 1))],
    ),
    clipBehavior: Clip.antiAlias,
    child: emoji == '🌐'
        ? const CustomPaint(painter: _PixelWorldMapPainter(), size: Size.infinite)
        : Text(emoji, style: TextStyle(fontSize: height * .78, height: 1), textAlign: TextAlign.center),
  );
}

class _PixelWorldMapPainter extends CustomPainter {
  const _PixelWorldMapPainter();

  static const _map = <String>[
    '.....####........###..',
    '....######.......####.',
    '..#########......####.',
    '.##########...########',
    '.#########....########',
    '..######......#######.',
    '....####.......#####..',
    '.....###.......####...',
    '......##........##....',
    '.......#..............',
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rows = _map.length;
    final columns = _map.first.length;
    final cell = (size.width / columns).clamp(1.0, size.height / rows).toDouble();
    final pixel = cell * .78;
    final mapWidth = columns * cell;
    final mapHeight = rows * cell;
    final left = (size.width - mapWidth) / 2;
    final top = (size.height - mapHeight) / 2;
    final paint = Paint()..color = const Color(0xFF1684D8);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        if (_map[y][x] == '#') {
          canvas.drawRect(
            Rect.fromLTWH(left + x * cell + (cell - pixel) / 2,
                top + y * cell + (cell - pixel) / 2, pixel, pixel),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelWorldMapPainter oldDelegate) => false;
}


class TrafficSparklinePainter extends CustomPainter {
  TrafficSparklinePainter({required this.color, required this.samples});
  final Color color;
  final List<double> samples;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color.withOpacity(.7)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path();
    if (samples.length < 2 || samples.every((value) => value <= 0)) {
      final baseline = size.height - 5;
      path.moveTo(0, baseline);
      path.lineTo(size.width, baseline);
    } else {
      var maximum = 0.0;
      for (final value in samples) {
        if (value > maximum) maximum = value;
      }
      final span = (size.height - 8).clamp(1.0, size.height).toDouble();
      for (var i = 0; i < samples.length; i++) {
        final x = samples.length == 1 ? 0.0 : size.width * i / (samples.length - 1);
        final y = size.height - 4 - (samples[i] / maximum) * span;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant TrafficSparklinePainter oldDelegate) {
    if (oldDelegate.color != color || oldDelegate.samples.length != samples.length) return true;
    for (var i = 0; i < samples.length; i++) {
      if (oldDelegate.samples[i] != samples[i]) return true;
    }
    return false;
  }
}
), '') : endpoint, if (separator > 0) 'port': endpoint.substring(separator + 1), 'ping': '— ms'}];
    }
    try { return _extractConfigurations(format == 'json' ? jsonDecode(content) : loadYaml(content)); } catch (_) { return []; }
  }

  Future<void> _selectSavedProfileConfig(Map<String, String> profile, int index) async {
    if (profile['content'] != _profileContent) await _switchSavedProfile(profile);
    if (!mounted || profile['content'] != _profileContent || index >= _configurations.length) return;
    await _selectConfiguration(index);
  }

  String? _countryFromConfigName(String name) {
    final normalized = name.toUpperCase().replaceAll(RegExp(r'[^A-Z]+'), ' ');
    const aliases = <String, String>{
      'GERMANY': 'DE', 'DEUTSCHLAND': 'DE', 'USA': 'US', 'UNITED STATES': 'US',
      'AMERICA': 'US', 'UK': 'GB', 'UNITED KINGDOM': 'GB', 'BRITAIN': 'GB',
      'FRANCE': 'FR', 'NETHERLANDS': 'NL', 'HOLLAND': 'NL', 'JAPAN': 'JP',
      'SINGAPORE': 'SG', 'CANADA': 'CA', 'TURKEY': 'TR', 'TURKIYE': 'TR',
      'SWITZERLAND': 'CH', 'SWEDEN': 'SE', 'FINLAND': 'FI', 'NORWAY': 'NO',
      'ITALY': 'IT', 'SPAIN': 'ES', 'AUSTRALIA': 'AU', 'RUSSIA': 'RU',
      'POLAND': 'PL', 'UAE': 'AE', 'HONG KONG': 'HK', 'INDIA': 'IN',
      'BRAZIL': 'BR', 'KOREA': 'KR',
    };
    for (final entry in aliases.entries) {
      if (normalized.contains(entry.key)) return entry.value;
    }
    return null;
  }

  String _flagEmoji(String? countryCode) {
    if (countryCode == null || countryCode.length != 2) return '🌐';
    return String.fromCharCodes(countryCode.toUpperCase().codeUnits
        .map((unit) => 0x1F1E6 + unit - 0x41));
  }
  String tr(String en, String fa) => persian ? fa : en;

  void showPlusVpnMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      backgroundColor: const Color(0xFFED1844),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      duration: const Duration(seconds: 3),
    ));
  }

  Future<void> _renameProfile() async {
    if (!hasProfile) return;
    final controller = TextEditingController(text: selectedProfile);
    final renamed = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Rename profile', 'تغییر نام پروفایل')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Profile name', 'نام پروفایل')),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    final value = renamed?.trim();
    if (value != null && value.isNotEmpty && mounted) {
      setState(() => selectedProfile = value);
      await _persistProfile();
      showPlusVpnMessage(tr('Profile name updated', 'نام پروفایل تغییر کرد'));
    }
    controller.dispose();
  }

  bool _isSupportedShareLink(String line) => RegExp(
    r'^(vless|vmess|trojan|ss|ssr|hysteria2|hy2|tuic|wireguard|wg|socks4|socks5h|socks5|socks|https?)://',
    caseSensitive: false,
  ).hasMatch(line.trim());

  String? _normalizeShareLinkSubscription(String content) {
    List<String> cleanLines(String value) => value
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty &&
            !line.startsWith('#') &&
            !line.toLowerCase().startsWith('subscription-userinfo:'))
        .toList();

    bool isLinkList(String value) {
      final lines = cleanLines(value);
      return lines.isNotEmpty && lines.every(_isSupportedShareLink);
    }

    String? decode(String value) {
      try {
        final compact = value.replaceAll(RegExp(r'\s+'), '');
        final normalized = compact.replaceAll('-', '+').replaceAll('_', '/');
        final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
        return utf8.decode(base64.decode(padded), allowMalformed: false).trim();
      } catch (_) {
        return null;
      }
    }

    final trimmed = content.trim();
    if (isLinkList(trimmed)) return cleanLines(trimmed).join('\n');

    final decoded = decode(trimmed);
    if (decoded != null && isLinkList(decoded)) return cleanLines(decoded).join('\n');

    final decodedLines = <String>[];
    for (final line in cleanLines(trimmed)) {
      if (_isSupportedShareLink(line)) {
        decodedLines.add(line);
        continue;
      }
      final decodedLine = decode(line);
      if (decodedLine == null || !_isSupportedShareLink(decodedLine)) return null;
      decodedLines.add(decodedLine);
    }
    return decodedLines.isEmpty ? null : decodedLines.join('\n');
  }

  String _detectProfileFormat(String content, {String? extension}) {
    final trimmed = content.trimLeft();
    if (trimmed.startsWith('[Interface]')) return 'conf';
    if (_normalizeShareLinkSubscription(content) != null) return 'links';
    if (extension?.toLowerCase() == 'json' || trimmed.startsWith('{') || trimmed.startsWith('[')) return 'json';
    if (extension?.toLowerCase() == 'txt') return 'links';
    return 'yaml';
  }

  bool _validateProfile(String content, String format) {
    if (format == 'links' || _normalizeShareLinkSubscription(content) != null) {
      return _normalizeShareLinkSubscription(content) != null;
    }
    if (format == 'conf') {
      final hasInterface = RegExp(
        r'^\s*\[Interface\]\s*$',
        multiLine: true,
      ).hasMatch(content);
      final hasPeer = RegExp(
        r'^\s*\[Peer\]\s*$',
        multiLine: true,
      ).hasMatch(content);
      final hasPrivateKey = RegExp(
        r'^\s*PrivateKey\s*=\s*\S+',
        multiLine: true,
      ).hasMatch(content);
      return hasInterface && hasPeer && hasPrivateKey;
    }
    try {
      final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML, JSON or WireGuard .conf profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML، JSON یا WireGuard conf وارد کنید'));
      return;
    }
    final controller = TextEditingController(text: _profileContent);
    final edited = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Edit profile', 'ویرایش پروفایل')),
        content: SizedBox(
          width: 560,
          child: TextField(
            controller: controller,
            autofocus: true,
            minLines: 10,
            maxLines: 18,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: tr('Paste profile content', 'محتوای پروفایل را وارد کنید'),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    controller.dispose();
    if (edited == null || !mounted) return;
    if (!_validateProfile(edited, _profileFormat)) {
      showPlusVpnMessage(tr('Invalid profile syntax; changes were not saved', 'ساختار پروفایل معتبر نیست؛ تغییرات ذخیره نشد'));
      return;
    }
    final previousContent = _profileContent;
    setState(() {
      _profileContent = edited;
      _refreshConfigurations(edited, _profileFormat);
    });
    await _persistProfile(previousContent: previousContent);
    showPlusVpnMessage(tr('Profile content updated', 'محتوای پروفایل به‌روزرسانی شد'));
  }

  Future<void> _deleteProfile() async {
    if (!hasProfile) return;
    if (connected) {
      showPlusVpnMessage(tr('Disconnect before removing the active profile', 'برای حذف پروفایل فعال ابتدا اتصال را قطع کنید'));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('Delete profile?', 'حذف پروفایل؟')),
        content: Text(tr('This removes the profile from the current app view.', 'این کار پروفایل را از فهرست فعلی برنامه حذف می‌کند.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(tr('Cancel', 'انصراف'))),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr('Delete', 'حذف'), style: const TextStyle(color: Color(0xFFED1844))),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      _savedProfiles.removeWhere((p) => p['content'] == _profileContent);
      final next = _savedProfiles.isNotEmpty ? _savedProfiles.first : null;
      setState(() {
        hasProfile = next != null;
        selectedProfile = next?['name'] ?? tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileFormat = next?['format'] ?? 'yaml';
        _profileContent = next?['content'];
        _configurations = [];
        _selectedConfigurationIndex = 0;
        if (next != null && _profileContent != null) {
          hasProfile = _validateProfile(_profileContent!, _profileFormat);
          if (hasProfile) _refreshConfigurations(_profileContent!, _profileFormat);
        }
      });
      await _persistProfile();
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
      if (_profileFormat == 'conf') return null;
      final dynamic decoded = _profileFormat == 'json' ? jsonDecode(content) : loadYaml(content);
      if (decoded is! Map) return null;
      for (final entry in decoded.entries) {
        final key = entry.key.toString().toLowerCase().replaceAll('-', '_');
        if (key == 'subscription' || key == 'subscription_url' || key == 'subscriptionurl') {
          final value = entry.value;
          if (value is String) {
            final uri = Uri.tryParse(value.trim());
            if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty) {
              return uri.toString();
            }
          }
        }
      }
    } catch (_) {
      // Invalid content is rejected during import/edit validation.
    }
    return null;
  }

  Future<void> _copySubscriptionLink() async {
    final link = _profileFormat == 'links'
        ? _normalizeShareLinkSubscription(_profileContent ?? '')
        : _subscriptionLink();
    if (link == null) {
      showPlusVpnMessage(tr(
        'No subscription URL or share-link list was found in this profile',
        'آدرس اشتراک یا فهرست لینک سرورها در این پروفایل پیدا نشد',
      ));
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) {
      showPlusVpnMessage(tr('Subscription link copied', 'لینک اشتراک کپی شد'));
    }
  }

  Future<void> _exportProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a profile before exporting', 'برای خروجی گرفتن ابتدا پروفایل وارد کنید'));
      return;
    }
    final extension = _profileFormat == 'json'
        ? 'json'
        : _profileFormat == 'conf' ? 'conf' : (_profileFormat == 'links' || _profileFormat == 'subscription') ? 'txt' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || !hasProfile) {
      fileName = 'plusvpn-profile.$extension';
    } else if (!fileName.toLowerCase().endsWith('.$extension')) {
      fileName = '$fileName.$extension';
    }
    try {
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export profile', 'ذخیره فایل پروفایل'),
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [extension],
        bytes: Uint8List.fromList(utf8.encode(_profileContent!)),
      );
      if (!mounted) return;
      if (savedPath == null) return;
      showPlusVpnMessage(tr('Profile exported successfully', 'فایل پروفایل با موفقیت خروجی گرفته شد'));
    } catch (error) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not export profile', 'خروجی گرفتن از پروفایل ممکن نشد'));
    }
  }

  Future<void> _testConfigurationPing(int index, {required bool tcp}) async {
    if (index < 0 || index >= _configurations.length || !hasProfile || _profileContent == null) return;
    final config = _configurations[index];
    setState(() => config['ping'] = tr('Testing…', 'در حال تست…'));
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (index >= _runtimeServerConfigs.length) {
        throw const FormatException('The selected proxy could not be resolved by sing-box.');
      }
      final result = await SingBox.instance.ping(
        _runtimeServerConfigs[index],
        method: tcp ? SingBoxPingMethod.tcp : SingBoxPingMethod.proxyHead,
        timeout: const Duration(seconds: 12),
      );
      if (!mounted) return;
      if (result.success) {
        setState(() => config['ping'] = '${result.ping} ms');
        showPlusVpnMessage(tr(
          "${tcp ? 'TCP' : 'Proxy'} ping: ${result.ping} ms",
          "پینگ ${tcp ? 'TCP' : 'پروکسی'}: ${result.ping} میلی‌ثانیه",
        ));
      } else {
        setState(() => config['ping'] = tr('Failed', 'ناموفق'));
        showPlusVpnMessage(result.errorMessage ?? tr('Ping test failed', 'تست پینگ ناموفق بود'));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Failed', 'ناموفق'));
      showPlusVpnMessage(tr('Ping test failed: $error', 'تست پینگ ناموفق بود: $error'));
    }
  }

  Future<void> _testConfigurationTcpPing(int index) =>
      _testConfigurationPing(index, tcp: true);

  Future<void> _testConfigurationProxyPing(int index) =>
      _testConfigurationPing(index, tcp: false);

  Future<void> _selectConfiguration(int index) async {
    if (index < 0 || index >= _configurations.length) return;
    if (!connected) {
      setState(() => _selectedConfigurationIndex = index);
      return;
    }
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (index >= _runtimeServerConfigs.length) {
        throw const FormatException('Selected server is not available in the active profile.');
      }
      final server = _runtimeServerConfigs[index];
      final group = _liveGroups.where((candidate) =>
          candidate.items.any((item) => item.tag == server.name)).firstOrNull;
      if (group == null) {
        throw StateError('The selected server is not present in the active sing-box selector group.');
      }
      await SingBox.instance.selectOutbound(group.tag, server.name);
      await SingBox.instance.setActiveServerConfig(server.id);
      if (mounted) setState(() {
        _selectedConfigurationIndex = index;
        _activeConfigurationIndex = index;
      });
      _recordLog('INFO', 'Selected proxy server ${server.name}');
      if (mounted) showPlusVpnMessage(tr('Server switched: ${server.name}', 'سرور تغییر کرد: ${server.name}'));
    } catch (error) {
      _recordLog('ERROR', 'Server selection failed: $error');
      if (mounted) showPlusVpnMessage(tr('Could not switch server: $error', 'تغییر سرور ممکن نشد: $error'));
    }
  }

  Future<SingBoxServerConfig> _getServerConfigAt(int index) async {
    if (_runtimeServerConfigs.length != _configurations.length) {
      _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
    }
    if (index < 0 || index >= _runtimeServerConfigs.length) {
      throw const FormatException('Could not resolve the selected server profile.');
    }
    return _runtimeServerConfigs[index];
  }

  String _shareTextForServer(SingBoxServerConfig server) {
    if (server.link != null && server.link!.isNotEmpty) return server.link!;
    if (server.outbound != null) {
      try {
        return SingBoxShareLink.toLink(server.outbound!);
      } catch (_) {}
    }
    return server.config;
  }

  Future<void> _showQrCode(String data, String title) async {
    if (data.length > 2400) {
      showPlusVpnMessage(tr(
        'This content is too large for a reliable QR code. Use Share or Export instead.',
        'محتوا برای QR مطمئن بیش از حد بزرگ است؛ از اشتراک‌گذاری یا خروجی فایل استفاده کنید.',
      ));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 280,
          height: 300,
          child: Column(children: [
            Expanded(child: QrImageView(
              data: data,
              version: QrVersions.auto,
              size: 260,
              backgroundColor: Colors.white,
              errorCorrectionLevel: QrErrorCorrectLevel.M,
            )),
            Text(tr('Scan to import this configuration', 'برای واردکردن این کانفیگ اسکن کنید'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
      ),
    );
  }

  Future<void> _shareProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a profile before sharing', 'برای اشتراک‌گذاری ابتدا پروفایل وارد کنید'));
      return;
    }
    try {
      await Share.share(_profileContent!, subject: selectedProfile);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not open the share sheet: $error', 'بازکردن منوی اشتراک‌گذاری ممکن نشد: $error'));
    }
  }

  Future<void> _showProfileQr() async {
    if (!hasProfile || _profileContent == null) return;
    await _showQrCode(_profileContent!, selectedProfile);
  }

  Future<void> _shareConfiguration(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await Share.share(_shareTextForServer(server), subject: server.name);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not share this configuration: $error', 'اشتراک‌گذاری این کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _showConfigurationQr(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await _showQrCode(_shareTextForServer(server), server.name);
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not create QR code: $error', 'ساخت QR ممکن نشد: $error'));
    }
  }

  Future<void> _copyConfigurationLink(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      await Clipboard.setData(ClipboardData(text: _shareTextForServer(server)));
      if (mounted) showPlusVpnMessage(tr('Configuration copied to clipboard', 'کانفیگ در کلیپ‌بورد کپی شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not copy configuration: $error', 'کپی کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _exportConfiguration(int index) async {
    try {
      final server = await _getServerConfigAt(index);
      final text = _shareTextForServer(server);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export configuration', 'خروجی کانفیگ'),
        fileName: '${server.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')}.txt',
        type: FileType.custom,
        allowedExtensions: ['txt'],
        bytes: Uint8List.fromList(utf8.encode(text)),
      );
      if (path != null && mounted) showPlusVpnMessage(tr('Configuration exported', 'کانفیگ خروجی گرفته شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not export configuration: $error', 'خروجی کانفیگ ممکن نشد: $error'));
    }
  }

  Future<void> _handleConfigurationAction(int index, int action) async {
    if (index < 0 || index >= _configurations.length) return;
    setState(() => _selectedConfigurationIndex = index);
    final currentName = _configurations[index]['name'] ?? 'Config ${index + 1}';
    switch (action) {
      case 4:
        final controller = TextEditingController(text: currentName);
        final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
          title: Text(tr('Rename configuration', 'تغییر نام کانفیگ')),
          content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(labelText: tr('Configuration name', 'نام کانفیگ'))),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(tr('Save', 'ذخیره')))],
        ));
        controller.dispose();
        if (value != null && value.trim().isNotEmpty && mounted) {
          setState(() => _configurations[index]['name'] = value.trim());
          showPlusVpnMessage(tr('Configuration renamed', 'نام کانفیگ تغییر کرد'));
        }
        return;
      case 9:
        final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text(tr('Delete configuration?', 'حذف کانفیگ؟')),
          content: Text(tr('Remove this configuration from the current list?', 'این کانفیگ از فهرست فعلی حذف شود؟')),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'انصراف'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Delete', 'حذف'), style: const TextStyle(color: Color(0xFFED1844))))],
        ));
        if (confirmed == true && mounted) {
          setState(() {
            _configurations.removeAt(index);
            if (_configurations.isEmpty) _selectedConfigurationIndex = 0;
            else if (_selectedConfigurationIndex >= _configurations.length) _selectedConfigurationIndex = _configurations.length - 1;
          });
          showPlusVpnMessage(tr('Configuration removed from the current list', 'کانفیگ از فهرست فعلی حذف شد'));
        }
        return;
      case 7:
        await _testConfigurationTcpPing(index);
        return;
      case 8:
        await _testConfigurationProxyPing(index);
        return;
      case 3:
        showPlusVpnMessage(tr('Per-config editing needs a config-specific parser/editor', 'ویرایش مستقل کانفیگ به ویرایشگر اختصاصی نیاز دارد'));
        return;
      case 0:
        await _shareConfiguration(index);
        return;
      case 1:
        await _showConfigurationQr(index);
        return;
      case 2:
        await _copyConfigurationLink(index);
        return;
      case 5:
        showPlusVpnMessage(tr('Create a proxy group in the imported profile to group this server.', 'برای گروه‌بندی این سرور، گروه پروکسی را در پروفایل واردشده تعریف کنید.'));
        return;
      case 6:
        await _exportConfiguration(index);
        return;
    }
  }

  Future<void> _moveProfileToGroup(Map<String, String> profile) async {
    final controller = TextEditingController(text: profile['group'] ?? '');
    final group = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Move to Group', 'انتقال به گروه')),
        content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(labelText: tr('Group name', 'نام گروه'), hintText: tr('e.g. Work, Travel, Favorites', 'مثلاً کاری، سفر، موردعلاقه'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(tr('Save', 'ذخیره'))),
        ],
      ),
    );
    controller.dispose();
    if (group == null || group.isEmpty) return;
    profile['group'] = group;
    await _secureStore.write(key: _profilesSecretKey, value: jsonEncode(_savedProfiles));
    if (mounted) {
      setState(() {});
      showPlusVpnMessage(tr('Profile moved to $group', 'پروفایل به گروه $group منتقل شد'));
    }
  }

  Future<void> _handleProfileAction(int action) async {
    switch (action) {
      case 0:
        await _shareProfile();
        return;
      case 1:
        await _showProfileQr();
        return;
      case 2:
        _copySubscriptionLink();
        return;
      case 5:
        final profile = _savedProfiles.where((p) => p['content'] == _profileContent).firstOrNull;
        if (profile != null) await _moveProfileToGroup(profile);
        return;
      case 6:
        _exportProfile();
        return;
      case 3:
        _editProfile();
        return;
      case 4:
        _renameProfile();
        return;
      case 9:
        _deleteProfile();
        return;
      case 7:
        if (_configurations.isEmpty) {
          showPlusVpnMessage(tr('No proxy is available to test', 'پروکسی‌ای برای آزمایش وجود ندارد'));
        } else {
          await _testConfigurationTcpPing(_selectedConfigurationIndex);
        }
        return;
      case 8:
        if (_configurations.isEmpty) {
          showPlusVpnMessage(tr('No proxy is available to test', 'پروکسی‌ای برای آزمایش وجود ندارد'));
        } else {
          await _testConfigurationProxyPing(_selectedConfigurationIndex);
        }
        return;
      default:
        showPlusVpnMessage(tr('This action is not available for the current profile', 'این عملیات برای پروفایل فعلی در دسترس نیست'));
    }
  }

  Widget profileMenu() => PopupMenuButton<int>(
    tooltip: tr('Profile actions', 'عملیات پروفایل'),
    constraints: const BoxConstraints(minWidth: 0, maxWidth: 230),
    onSelected: _handleProfileAction,
    itemBuilder: (context) => [
      _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
      _profileMenuItem(1, Icons.qr_code, 'اشتراک‌گذاری از طریق QR', 'Share via QR'),
      _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
      _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
      _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
      _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to Group'),
      _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
      _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
      _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
      const PopupMenuItem<int>(
        enabled: false,
        height: 1,
        padding: EdgeInsets.zero,
        child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844)),
      ),
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert, size: 26),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) {
    // Keep ordinary actions compact on one line; only the subscription-link
    // action gets extra height when its localized label needs a second line.
    final label = tr(en, fa);
    final wraps = value == 2;
    return PopupMenuItem<int>(
      value: value,
      height: wraps ? 48 : 38,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 0),
      child: SizedBox(
        width: 190,
        child: Row(
          textDirection: TextDirection.rtl,
          children: [
            Icon(icon, size: 18, color: destructive ? const Color(0xFFED1844) : null),
            const SizedBox(width: 7),
            Expanded(child: Text(
              label,
              textDirection: TextDirection.rtl,
              textAlign: TextAlign.right,
              maxLines: wraps ? 2 : 1,
              softWrap: wraps,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.08,
                color: destructive ? const Color(0xFFED1844) : null,
                fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
              ),
            )),
          ],
        ),
      ),
    );
  }

  Future<void> _importProfileContent(String content, String format, String name) async {
    if (!_validateProfile(content, format)) {
      if (mounted) showPlusVpnMessage(tr('Invalid profile structure or WireGuard .conf file', 'ساختار پروفایل یا فایل WireGuard conf معتبر نیست'));
      return;
    }
    if (!mounted) return;
    // Re-importing identical content selects the existing saved profile.
    // Different content always gets its own record, even when filenames or
    // subscription names are identical.
    final normalizedLinks = _normalizeShareLinkSubscription(content);
    if (normalizedLinks != null) {
      format = normalizedLinks.split('\\n').length > 1 ? 'subscription' : 'links';
    }
    final existing = _savedProfiles.where((p) => p['content'] == content).firstOrNull;
    final baseName = name.trim().isEmpty ? tr('Imported profile', 'پروفایل واردشده') : name.trim();
    var uniqueName = existing?['name'] ?? baseName;
    if (existing == null) {
      var suffix = 2;
      while (_savedProfiles.any((p) => p['name'] == uniqueName)) {
        uniqueName = '$baseName ($suffix)';
        suffix++;
      }
    }
    _runtimeServerConfigs = [];
    setState(() {
      selectedProfile = uniqueName;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    await _persistProfile();
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  Future<void> _importProfileFromUrl() async {
    final urlController = TextEditingController();
    final nameController = TextEditingController();
    final input = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Import profile from URL', 'وارد کردن پروفایل از لینک')),
        content: SizedBox(width: 520, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: urlController, autofocus: true, keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: tr('Subscription or profile URL', 'لینک اشتراک یا پروفایل'), hintText: 'https://example.com/profile.yaml')),
          const SizedBox(height: 10),
          TextField(controller: nameController,
            decoration: InputDecoration(labelText: tr('Profile name (optional)', 'نام پروفایل (اختیاری)'))),
          const SizedBox(height: 8),
          Text(tr('Supports YAML, JSON, WireGuard .conf and sing-box proxy-link subscriptions.', 'لینک مستقیم متن YAML، JSON یا WireGuard conf پشتیبانی می‌شود. اشتراک‌های لینک پروکسی مثل VLESS/VMess به موتور سازگار نیاز دارند.'),
            style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, {'url': urlController.text.trim(), 'name': nameController.text.trim()}),
            child: Text(tr('Download & import', 'دریافت و وارد کردن'))),
        ],
      ),
    );
    urlController.dispose();
    nameController.dispose();
    if (input == null || input['url']!.isEmpty || !mounted) return;
    final uri = Uri.tryParse(input['url']!);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.isEmpty) {
      showPlusVpnMessage(tr('Enter a valid HTTP or HTTPS URL', 'لینک HTTP یا HTTPS معتبر وارد کنید'));
      return;
    }
    showPlusVpnMessage(tr('Downloading profile…', 'در حال دریافت پروفایل…'));
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.userAgentHeader, 'PlusVPN/1.0');
      final response = await request.close().timeout(const Duration(seconds: 25));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = await response.fold<List<int>>([], (all, chunk) {
        all.addAll(chunk);
        if (all.length > 5 * 1024 * 1024) throw const FormatException('Profile exceeds 5 MB');
        return all;
      }).timeout(const Duration(seconds: 30));
      var content = utf8.decode(bytes, allowMalformed: false).trim();
      var format = _detectProfileFormat(content, extension: uri.pathSegments.isEmpty
          ? null : uri.pathSegments.last.split('.').last);
      if (!_validateProfile(content, format)) {
        try {
          final decodedBytes = base64.decode(content.replaceAll(RegExp(r'\s+'), ''));
          final decodedContent = utf8.decode(decodedBytes).trim();
          final decodedFormat = decodedContent.startsWith('[Interface]') ? 'conf'
              : decodedContent.startsWith('{') ? 'json' : 'yaml';
          if (_validateProfile(decodedContent, decodedFormat)) {
            content = decodedContent;
            format = decodedFormat;
          }
        } catch (_) {}
      }
      if (!_validateProfile(content, format)) {
        throw const FormatException('Downloaded content is not a supported profile');
      }
      final profileName = input['name']!.isNotEmpty ? input['name']!
          : (uri.pathSegments.isNotEmpty && uri.pathSegments.last.isNotEmpty
              ? uri.pathSegments.last : tr('Downloaded profile', 'پروفایل دریافت‌شده'));
      await _importProfileContent(content, format, profileName);
    } catch (error) {
      _recordLog('ERROR', 'URL profile import failed: $error');
      if (mounted) showPlusVpnMessage(tr('Download failed or URL content is not a supported YAML, JSON or WireGuard profile', 'دریافت ناموفق بود یا محتوای لینک پروفایل YAML، JSON یا WireGuard معتبر نیست'));
    } finally {
      client?.close(force: true);
    }
  }

  Future<void> importProfile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json', 'conf', 'txt'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (mounted) showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }
    final extension = (file.extension ?? '').toLowerCase();
    final format = _detectProfileFormat(utf8.decode(bytes, allowMalformed: true), extension: extension);
    try {
      await _importProfileContent(utf8.decode(bytes), format, file.name);
    } catch (_) {
      if (mounted) showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
    }
  }

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final content = data?.text?.trim();
    if (content == null || content.isEmpty) {
      if (mounted) showPlusVpnMessage(tr('Clipboard is empty', 'محتوای کلیپ‌بورد خالی است'));
      return;
    }
    final format = _detectProfileFormat(content);
    await _importProfileContent(content, format, tr('Clipboard profile', 'پروفایل کلیپ‌بورد'));
  }

  Future<void> _pasteProfileContent() async {
    final controller = TextEditingController();
    final content = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')),
        content: SizedBox(width: 520, child: TextField(
          controller: controller, minLines: 8, maxLines: 16, autofocus: true,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(hintText: tr('Paste YAML, JSON or WireGuard .conf here', 'محتوای YAML، JSON یا WireGuard conf را اینجا بچسبانید')),
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel', 'انصراف'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text(tr('Import', 'وارد کردن'))),
        ],
      ),
    );
    controller.dispose();
    if (content == null || content.trim().isEmpty) return;
    final text = content.trim();
    final format = _detectProfileFormat(text);
    await _importProfileContent(text, format, tr('Pasted profile', 'پروفایل چسبانده‌شده'));
  }

  Future<void> _showAddProfileOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Add profile', 'افزودن پروفایل'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          ListTile(leading: const Icon(Icons.folder_open, color: Color(0xFF526DDB)), title: Text(tr('Choose file from device', 'انتخاب فایل از گوشی')), subtitle: Text(tr('YAML, JSON, WireGuard or proxy-link subscriptions', 'YAML، JSON، WireGuard یا اشتراک لینک پروکسی')), onTap: () { Navigator.pop(ctx); importProfile(); }),
          ListTile(leading: const Icon(Icons.content_paste, color: Color(0xFF526DDB)), title: Text(tr('Import from clipboard', 'وارد کردن از کلیپ‌بورد')), subtitle: Text(tr('Copy a profile text, then import it', 'متن پروفایل را کپی و وارد کنید')), onTap: () { Navigator.pop(ctx); _importFromClipboard(); }),
          ListTile(leading: const Icon(Icons.link, color: Color(0xFF526DDB)), title: Text(tr('Import from URL', 'وارد کردن از لینک')), subtitle: Text(tr('Download profile or subscription file', 'دریافت فایل پروفایل یا اشتراک')), onTap: () { Navigator.pop(ctx); _importProfileFromUrl(); }),
          ListTile(leading: const Icon(Icons.edit_note, color: Color(0xFF526DDB)), title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')), subtitle: Text(tr('Paste YAML, JSON, WireGuard or proxy links manually', 'چسباندن دستی YAML، JSON، WireGuard یا لینک پروکسی')), onTap: () { Navigator.pop(ctx); _pasteProfileContent(); }),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(
      body: SafeArea(child: ListView(padding: EdgeInsets.all(_activeTab == 0 ? 13 : 18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, child: Text(persian ? 'English' : 'فارسی'))),
      dashboardPanel(SizedBox(height: 210, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          pill(
            tr(
              !_tunnelStateKnown ? 'Checking' : connected ? 'Connected' : 'Disconnected',
              !_tunnelStateKnown ? 'در حال بررسی' : connected ? 'متصل' : 'قطع',
            ),
            color: !_tunnelStateKnown
                ? const Color(0xFFE8A23A)
                : connected ? const Color(0xFF16A765) : const Color(0xFF8A94A6),
          ),
          const SizedBox(width: 8),
          pill(tr('Home','خانه')),
          const Spacer(),
          Text(tr('IP unavailable', 'آی‌پی در دسترس نیست'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.blueGrey)),
        ])),
        Positioned(left: 105, top: 88, child: Opacity(
          opacity: .43,
          child: CountryFlag(emoji: _flagEmoji(_selectedCountryCode), width: 190, height: 72),
        )),
        Positioned(left: 30, top: 96, child: IgnorePointer(child: AnimatedOpacity(
          opacity: connected ? 1 : 0,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut,
          child: const PlusVpnMark(size: 70),
        ))),
        Positioned(left: 30, top: 166, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Run time','زمان اجرا')), Text(_formatSessionDuration(_liveStats?.duration), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
        ])),
        Positioned(right: 8, top: 28, child: Column(children: [
          AnimatedBuilder(
            animation: _powerPulseController,
            builder: (context, _) {
              final pulseActive = _powerPulseController.isAnimating;
              final wave = pulseActive
                  ? math.sin(_powerPulseController.value * math.pi * 8)
                  : 0.0;
              final stateColor = const Color(0xFFED1945);
              final outer = stateColor.withOpacity(connected ? .20 : .16);
              final middle = stateColor.withOpacity(connected ? .30 : .25);
              final inner = stateColor.withOpacity(connected ? .43 : .36);
              return SizedBox(
                width: 124,
                height: 124,
                child: Stack(alignment: Alignment.center, children: [
                  // The broad halo gently expands/contracts; the smaller shaded rings
                  // follow at reduced amplitude to keep the pulse soft and layered.
                  Transform.scale(scale: 1.0 + wave * .055, child: Container(
                    width: 120, height: 120,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: outer),
                  )),
                  Transform.scale(scale: 1.0 + wave * .032, child: Container(
                    width: 104, height: 104,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: middle),
                  )),
                  Transform.scale(scale: 1.0 + wave * .018, child: Container(
                    width: 88, height: 88,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: inner),
                  )),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: (_tunnelRequestInProgress || !_tunnelStateKnown) ? null : () {
                        _powerPulseController.forward(from: 0);
                        _toggleTunnel();
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeInOut,
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFFED1945),
                          boxShadow: [BoxShadow(
                            color: stateColor.withOpacity(connected ? .34 : .24),
                            blurRadius: connected ? 24 : 17,
                            spreadRadius: connected ? 5 : 2,
                          )],
                        ),
                        child: _tunnelRequestInProgress
                            ? Icon(Icons.more_horiz, color: Colors.white, size: 34)
                            : SizedBox(
                                width: 42,
                                height: 42,
                                child: Stack(alignment: Alignment.center, children: [
                                  Container(width: 42, height: 12, color: Colors.white),
                                  Container(width: 12, height: 42, color: Colors.white),
                                ]),
                        ),
                      ),
                    ),
                  ),
                ]),
              );
            },
          ),
          const SizedBox(height: 3),
          Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      if (_savedProfiles.isNotEmpty) ...[
        const SizedBox(height: 7),
        dashboardPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.folder_copy_outlined, tr('Manual profiles & configs', 'پروفایل‌ها و کانفیگ‌های دستی'))),
            Text('${_savedProfiles.length}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 6),
          Text(tr('Tap a saved profile to load its complete server list below. Then tap a server row to select it; connect to activate, or tap while connected to switch if the engine supports it.', 'برای بارگذاری همه سرورهای هر پروفایل، روی آن بزنید. سپس ردیف سرور را انتخاب کنید؛ برای فعال‌سازی وصل شوید یا هنگام اتصال، در صورت پشتیبانی موتور، روی سرور بزنید تا تغییر کند.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          const SizedBox(height: 6),
          for (final profile in _savedProfiles)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () { if (profile['content'] != _profileContent) _switchSavedProfile(profile); },
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                decoration: BoxDecoration(color: profile['content'] == _profileContent ? const Color(0xFFE9ECFF) : const Color(0xFFF9FAFF), borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Icon(profile['content'] == _profileContent ? Icons.radio_button_checked : Icons.insert_drive_file_outlined, color: profile['content'] == _profileContent ? const Color(0xFF526DDB) : Colors.blueGrey, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(profile['name'] ?? tr('Manual profile', 'پروفایل دستی'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                  Text((profile['format'] ?? '').toUpperCase(), style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                  if (profile['content'] == _profileContent) const Padding(padding: EdgeInsets.only(left: 5), child: Icon(Icons.check_circle, color: Color(0xFF16A765), size: 16)),
                ]),
              ),
            ),
          const SizedBox(height: 3),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () => setState(() => _activeTab = 2), icon: const Icon(Icons.manage_accounts_outlined, size: 16), label: Text(tr('Manage all profiles', 'مدیریت همه پروفایل‌ها'))),
        ])),
      ],
      if (_configurations.isNotEmpty) ...[
        const SizedBox(height: 7),
        dashboardPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.dns_outlined, tr('Proxies', 'پروکسی‌ها'))),
            IconButton(tooltip: tr('Quick proxy access', 'دسترسی سریع پروکسی‌ها'), onPressed: () => _showDashboardQuickSheet(profiles: false), icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFF526DDB))),
            Text('${_configurations.length} ${tr('available', 'موجود')}',
              style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F5FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(children: [
              CountryFlag(emoji: _flagEmoji(_dashboardConfigurationIndex >= 0 ? _configurations[_dashboardConfigurationIndex]['country'] : null), width: 32, height: 21),
              const SizedBox(width: 7),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_dashboardConfigurationIndex >= 0 ? _configurations[_dashboardConfigurationIndex]['name']! : tr('No active proxy', 'پروکسی فعالی نیست'),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                Text(connected ? tr('Active proxy', 'پروکسی فعال') : tr('Selected proxy', 'پروکسی انتخاب‌شده'),
                  style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
              ])),
              pill(_dashboardConfigurationIndex >= 0 ? (_configurations[_dashboardConfigurationIndex]['ping'] ?? '— ms') : '— ms'),
              const SizedBox(width: 6),
              Icon(connected && _dashboardConfigurationIndex >= 0 ? Icons.check_circle : Icons.radio_button_unchecked, color: connected && _dashboardConfigurationIndex >= 0 ? const Color(0xFF16A765) : const Color(0xFF526DDB), size: 20),
            ]),
          ),
          const SizedBox(height: 7),
          // Show every imported endpoint in the dashboard list, including the
          // currently selected or connected one. Selection/connection status is
          // represented by the trailing icon instead of hiding that row.
          for (var i = 0; i < _configurations.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _selectConfiguration(i),
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 1),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(children: [
                  CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 30, height: 20),
                  const SizedBox(width: 7),
                  Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                  Text(_configurations[i]['ping'] ?? '— ms', style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                  const SizedBox(width: 5),
                  Icon(
                    connected && i == _activeConfigurationIndex
                        ? Icons.check_circle
                        : i == _selectedConfigurationIndex
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                    color: connected && i == _activeConfigurationIndex
                        ? const Color(0xFF16A765)
                        : i == _selectedConfigurationIndex
                            ? const Color(0xFF526DDB)
                            : Colors.blueGrey,
                    size: 16,
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: () => setState(() => _activeTab = 1),
            icon: const Icon(Icons.arrow_forward, size: 17),
            label: Text(tr('Manage proxies', 'مدیریت پروکسی‌ها')),
          )),
        ])),
      ],

      ] else if (_activeTab == 1) ...[
        _proxiesTab(),
      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else if (_activeTab == 3) ...[
        _toolsTab(),
      ] else ...[
        _vpnHubTab(),
      ],
    ])),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 7),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(.07),
                  blurRadius: 14,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
              nav(Icons.language, tr('Proxies','پروکسی‌ها'), 1),
              nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
              nav(Icons.work, tr('Tools','ابزارها'), 3),
              nav(Icons.hub_outlined, tr('VPN Hub','مرکز سرویس‌ها'), 4),
            ]),
          ),
        ),
      ),
    ),
  );

  Future<void> _openExternal(String url) async {
    final uri = Uri.parse(url);
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
        showPlusVpnMessage(tr('Could not open the link', 'باز کردن لینک ممکن نشد'));
      }
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not open link: $error', 'باز کردن لینک ناموفق بود: $error'));
    }
  }

  Widget _vpnHubTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.hub_outlined, tr('VPN Hub', 'مرکز موتورهای VPN'),
      tr('Multi-engine protocol hub · real capability status', 'مرکز چندموتوره پروتکل‌ها · وضعیت واقعی قابلیت‌ها')),
    const SizedBox(height: 16),
    _vpnHubEngineCatalog(),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.cloud_outlined, color: Color(0xFF526DDB), size: 27)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Cloudflare WARP', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text(tr('Service integration / sing-box profile', 'یکپارچه‌سازی سرویس / پروفایل sing-box'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
      ]),
      const SizedBox(height: 12),
      Text(tr('Native WARP account registration and a dedicated MASQUE engine are not implemented. WARP may run only when a valid compatible sing-box profile is imported and supported by the active core.', 'ثبت خودکار حساب WARP و موتور اختصاصی MASQUE پیاده‌سازی نشده است. WARP فقط در صورت واردکردن پروفایل معتبر و سازگار sing-box و پشتیبانی هسته قابل اجراست.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.file_upload_outlined),
          label: Text(tr('Import WARP config', 'وارد کردن کانفیگ WARP')))),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton.icon(onPressed: () => _openExternal('https://one.one.one.one/'),
          icon: const Icon(Icons.open_in_new), label: Text(tr('Official WARP', 'WARP رسمی')))),
      ]),
    ])),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFF9E3E7), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.shield_outlined, color: Color(0xFFED1844), size: 27)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Mozilla VPN', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text(tr('External official service · not a PlusVPN engine', 'سرویس رسمی خارجی · موتور داخلی PlusVPN نیست'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
      ]),
      const SizedBox(height: 12),
      Text(tr('Mozilla VPN requires its own account and app. Android allows one system VPN tunnel at a time; it cannot run simultaneously with PlusVPN’s sing-box tunnel. This entry is an external service shortcut, not an internal protocol adapter.', 'Mozilla VPN حساب و اپ رسمی خودش را می‌خواهد. اندروید هم‌زمان فقط یک تونل VPN سیستمی دارد و کنار sing-box PlusVPN اجرا نمی‌شود. این مورد میانبر سرویس خارجی است، نه آداپتور پروتکل داخلی.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, child: FilledButton.icon(
        onPressed: () => _openExternal('https://play.google.com/store/apps/details?id=org.mozilla.firefox.vpn'),
        icon: const Icon(Icons.shop_outlined), label: Text(tr('Get Mozilla VPN', 'دریافت Mozilla VPN')))),
    ])),
    const SizedBox(height: 14),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(Icons.public, tr('Firefox VPN', 'Firefox VPN')),
      const SizedBox(height: 8),
      Text(tr('Firefox browser-level VPN/proxy functionality is distinct from Mozilla VPN device-wide service. No native Firefox browser tunnel control or full-device engine is currently integrated here.', 'قابلیت VPN/پروکسی در سطح مرورگر Firefox با سرویس تمام‌دستگاهی Mozilla VPN متفاوت است. کنترل تونل مرورگر یا موتور تمام‌دستگاهی Firefox در این برنامه یکپارچه نشده است.'),
        style: const TextStyle(fontSize: 12, height: 1.4)),
      const SizedBox(height: 10),
      OutlinedButton.icon(onPressed: () => _openExternal('https://www.mozilla.org/firefox/'),
        icon: const Icon(Icons.open_in_new), label: Text(tr('Firefox official site', 'وب‌سایت رسمی Firefox'))),
    ])),
    const SizedBox(height: 10),
    Text(tr('Protocol recognition, valid configuration, engine availability, and a real connected tunnel are separate states. Hub never marks an adapter-required protocol as connected.', 'شناسایی پروتکل، کانفیگ معتبر، آماده‌بودن موتور و تونل واقعاً متصل چهار وضعیت جدا هستند. Hub پروتکل نیازمند آداپتور را متصل نمایش نمی‌دهد.'),
      style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
  ]);

  Widget _vpnHubEngineCatalog() {
    final catalog = <({String name, String detail, bool ready, String protocol})>[
      (name: 'sing-box', detail: tr('Integrated engine · JSON/YAML profiles', 'موتور یکپارچه · پروفایل JSON/YAML'), ready: true, protocol: 'sing-box'),
      (name: 'WireGuard', detail: tr('Recognized · native adapter/config bridge required', 'شناسایی می‌شود · آداپتور بومی/تبدیل کانفیگ لازم است'), ready: false, protocol: 'WireGuard'),
      (name: 'VMess / VLESS / Trojan / Shadowsocks', detail: tr('URI recognized · conversion and adapter validation required', 'URI شناسایی می‌شود · تبدیل و اعتبارسنجی آداپتور لازم است'), ready: false, protocol: 'Proxy URI'),
      (name: 'ShadowsocksR (SSR)', detail: tr('Import recognized · dedicated engine required', 'ورود شناسایی می‌شود · موتور اختصاصی لازم است'), ready: false, protocol: 'SSR'),
      (name: 'SSTP', detail: tr('Protocol recognized · native engine not integrated', 'پروتکل شناسایی می‌شود · موتور بومی یکپارچه نیست'), ready: false, protocol: 'SSTP'),
      (name: 'SoftEther VPN', detail: tr('Protocol recognized · native engine not integrated', 'پروتکل شناسایی می‌شود · موتور بومی یکپارچه نیست'), ready: false, protocol: 'SoftEther'),
      (name: 'L2TP / IPsec', detail: tr('Protocol recognized · Android engine/platform validation required', 'پروتکل شناسایی می‌شود · موتور و محدودیت‌های Android نیازمند بررسی است'), ready: false, protocol: 'L2TP/IPsec'),
      (name: 'Hysteria / Hysteria 2 / TUIC', detail: tr('URI recognized · core-version and conversion validation required', 'URI شناسایی می‌شود · نسخه هسته و تبدیل نیازمند اعتبارسنجی است'), ready: false, protocol: 'Modern proxy'),
    ];
    return panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(Icons.memory_outlined, tr('Engine registry & execution readiness', 'رجیستری موتور و آمادگی اجرا')),
      const SizedBox(height: 10),
      for (final engine in catalog) Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(engine.ready ? Icons.check_circle : Icons.build_circle_outlined, color: engine.ready ? const Color(0xFF16A765) : const Color(0xFFB7791F), size: 20),
          const SizedBox(width: 9),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(engine.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            Text(engine.detail, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          ])),
          Text(engine.ready ? tr('Integrated', 'یکپارچه') : tr('Adapter needed', 'آداپتور لازم'), style: TextStyle(fontSize: 10, color: engine.ready ? const Color(0xFF16A765) : const Color(0xFFB7791F))),
        ]),
      ),
      const Divider(height: 18),
      Text(tr('Import a profile to inspect/manage it. This catalog is a capability declaration, not a claim that every listed protocol has a working tunnel implementation.', 'برای بررسی و مدیریت، پروفایل وارد کنید. این فهرست وضعیت قابلیت‌ها را اعلام می‌کند و ادعای وجود تونل اجرایی برای همه پروتکل‌ها نیست.'),
        style: const TextStyle(fontSize: 11, color: Colors.blueGrey, height: 1.4)),
      const SizedBox(height: 10),
      SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: _showAddProfileOptions,
        icon: const Icon(Icons.file_upload_outlined), label: Text(tr('Import / inspect profile', 'وارد کردن و بررسی پروفایل')))),
    ]));
  }

  Widget _sectionHeader(IconData icon, String title, String subtitle) =>
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 44, height: 44,
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(14)),
        child: Icon(icon, color: Theme.of(context).colorScheme.primary)),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 3),
        Text(subtitle, style: const TextStyle(color: Colors.blueGrey, fontSize: 13)),
      ])),
    ]);

  Widget _emptyState(IconData icon, String title, String subtitle, {Widget? action}) =>
    panel(SizedBox(width: double.infinity, child: Column(children: [
      const SizedBox(height: 18),
      Container(width: 76, height: 76,
        decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
        child: Icon(icon, size: 36, color: const Color(0xFF526DDB))),
      const SizedBox(height: 14),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: Colors.blueGrey)),
      if (action != null) ...[const SizedBox(height: 16), action],
      const SizedBox(height: 10),
    ])));

  Future<void> _showMozillaTestInfo() async {
    if (!hasProfile || _profileContent == null || _configurations.isEmpty) {
      showPlusVpnMessage(tr('Import a profile with proxy servers first', 'ابتدا پروفایلی شامل سرورهای پروکسی وارد کنید'));
      return;
    }
    try {
      if (_runtimeServerConfigs.length != _configurations.length) {
        _runtimeServerConfigs = await SingBox.instance.importServerConfigs(_profileContent!);
      }
      if (_runtimeServerConfigs.isEmpty) throw const FormatException('No supported proxy servers were imported.');
      if (mounted) setState(() {
        for (final config in _configurations) { config['ping'] = tr('Testing…', 'در حال تست…'); }
      });
      var tested = 0;
      await for (final result in SingBox.instance.pingServers(
        _runtimeServerConfigs,
        concurrency: 4,
        timeout: const Duration(seconds: 8),
      )) {
        final index = _runtimeServerConfigs.indexWhere((server) => server.id == result.serverId);
        if (index >= 0 && index < _configurations.length && mounted) {
          setState(() => _configurations[index]['ping'] =
              result.success ? '${result.ping} ms' : tr('Failed', 'ناموفق'));
          tested++;
        }
      }
      if (mounted) showPlusVpnMessage(tr('Tested $tested proxy servers', '$tested سرور پروکسی آزمایش شد'));
    } catch (error) {
      _recordLog('ERROR', 'Proxy latency test failed: $error');
      if (mounted) showPlusVpnMessage(tr('Proxy test failed: $error', 'آزمایش پروکسی ناموفق بود: $error'));
    }
  }

  Future<void> _showMozillaLocations() async {
    if (_configurations.isEmpty) {
      showPlusVpnMessage(tr('Import a profile to see its servers', 'برای مشاهده سرورها ابتدا پروفایل وارد کنید'));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFFFFF9F7),
      builder: (ctx) => SafeArea(child: SizedBox(
        height: MediaQuery.of(ctx).size.height * .72,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(18), child: Row(children: [
            Expanded(child: Text(tr('Imported proxy servers', 'سرورهای پروکسی واردشده'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
          ])),
          Expanded(child: ListView.separated(
            itemCount: _configurations.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, index) {
              final config = _configurations[index];
              return ListTile(
                leading: CountryFlag(emoji: _flagEmoji(config['country']), width: 42, height: 28),
                title: Text(config['name'] ?? "Server ${index + 1}"),
                subtitle: Text([
                  if (config['host'] != null) config['host']!,
                  if (config['port'] != null) ":${config['port']}",
                  config['ping'] ?? '— ms',
                ].join(' ')),
                trailing: index == _selectedConfigurationIndex
                    ? const Icon(Icons.check_circle, color: Color(0xFFED1844)) : null,
                onTap: () {
                  Navigator.pop(ctx);
                  _selectConfiguration(index);
                },
              );
            },
          )),
        ]),
      )),
    );
  }

  Widget _proxiesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.language, tr('Proxies', 'پروکسی‌ها'),
      tr('Your imported proxy endpoints', 'فهرست اتصال‌های پروکسی واردشده')),
    const SizedBox(height: 18),
    panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(color: const Color(0xFFF9E3E7), borderRadius: BorderRadius.circular(15)),
          child: const Icon(Icons.public, color: Color(0xFFED1844), size: 26)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Imported proxy servers', 'سرورهای پروکسی واردشده'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          Text(tr('Your profile endpoints and server details', 'سرورها و جزئیات پروفایل واردشده'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
        Text(_flagEmoji(_selectedCountryCode), style: const TextStyle(fontSize: 27)),
      ]),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton.icon(onPressed: _showMozillaLocations, icon: const Icon(Icons.flag_outlined), label: Text(tr('Servers & details', 'سرورها و جزئیات')))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(onPressed: () => _showMozillaTestInfo(), icon: const Icon(Icons.network_ping), label: Text(tr('Test all servers', 'تست همه سرورها')))),
      ]),
      const SizedBox(height: 8),
      Text(tr('Server latency is measured by the sing-box engine. Select any imported server to make it active.', 'تأخیر سرورها با موتور sing-box سنجیده می‌شود. برای فعال‌کردن هر سرور آن را انتخاب کنید.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
    ])),
    const SizedBox(height: 16),
    panel(Row(children: [
      Expanded(child: _statTile(tr('Total proxies','تعداد پروکسی‌ها'), _configurations.length.toString(), Icons.dns_outlined)),
      const SizedBox(width: 10),
      Expanded(child: _statTile(tr('Selected','انتخاب‌شده'), _configurations.isEmpty ? '—' : (_selectedConfigurationIndex + 1).toString(), Icons.check_circle_outline)),
    ])),
    const SizedBox(height: 16),
    if (_configurations.isEmpty)
      _emptyState(Icons.public_off, tr('No proxies yet','هنوز پروکسی‌ای وجود ندارد'),
        tr('Import a YAML or JSON profile to see its proxy list here.', 'برای نمایش فهرست، یک پروفایل YAML یا JSON وارد کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.file_open),
          label: Text(tr('Import profile','وارد کردن پروفایل'))))
    else
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.dns_outlined, tr('Available configurations','کانفیگ‌های موجود')),
        const SizedBox(height: 8),
        TextField(
          onChanged: (value) => setState(() => _proxySearch = value),
          decoration: InputDecoration(
            hintText: tr('Search by name or country', 'جست‌وجو بر اساس نام یا کشور'),
            prefixIcon: const Icon(Icons.search, color: Color(0xFF526DDB)),
            suffixIcon: _proxySearch.isEmpty ? null : IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () => setState(() => _proxySearch = ''),
            ),
            filled: true,
            fillColor: const Color(0xFFF3F5FF),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
          ),
        ),
        const SizedBox(height: 8),
        if (!_configurations.any((config) => config['name']!.toLowerCase().contains(_proxySearch.trim().toLowerCase()) || (config['country'] ?? '').toLowerCase().contains(_proxySearch.trim().toLowerCase())))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(child: Text(tr('No matching proxies', 'پروکسی مطابق جست‌وجو پیدا نشد'), style: const TextStyle(color: Colors.blueGrey))),
          ),
        Builder(builder: (context) {
          final query = _proxySearch.trim().toLowerCase();
          final visible = List<int>.generate(_configurations.length, (i) => i).where((i) =>
            _configurations[i]['name']!.toLowerCase().contains(query) ||
            (_configurations[i]['country'] ?? '').toLowerCase().contains(query)).toList();
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: visible.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: MediaQuery.sizeOf(context).width >= 600 ? 3 : 2,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: MediaQuery.sizeOf(context).width >= 600 ? 1.62 : 1.58,
            ),
            itemBuilder: (context, tile) {
              final i = visible[tile];
              final selected = i == _selectedConfigurationIndex;
              return InkWell(
                borderRadius: BorderRadius.circular(15),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFFF9E8EB) : const Color(0xFFF5E9EA),
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: selected ? const Color(0xFFED1844) : const Color(0xFFDCC9CE)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                      if (selected) const Icon(Icons.check_circle, color: Color(0xFFED1844), size: 20),
                      PopupMenuButton<int>(
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 0, maxWidth: 224),
                        iconSize: 20, icon: const Icon(Icons.more_vert, color: Color(0xFF5B4147)),
                        onSelected: (action) => _handleConfigurationAction(i, action),
                        itemBuilder: (context) => [
                          _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
                          _profileMenuItem(1, Icons.qr_code, 'اشتراک با QR', 'Share via QR'),
                          _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
                          _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
                          _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
                          _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
                          const PopupMenuItem<int>(
                            enabled: false,
                            height: 1,
                            padding: EdgeInsets.zero,
                            child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844)),
                          ),
                        ],
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Text(_configurations[i]['country'] ?? tr('Country unknown', 'کشور نامشخص'),
                      style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
                    const Spacer(),
                    Row(children: [
                      Expanded(child: Text(tr('Ping', 'پینگ'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey))),
                      Text(_configurations[i]['ping'] ?? '— ms', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.blueGrey)),
                      IconButton(
                        tooltip: tr('Test ping', 'تست پینگ'),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                        icon: const Icon(Icons.bolt, color: Color(0xFFED1844), size: 20),
                        onPressed: () => _testConfigurationTcpPing(i),
                      ),
                    ]),
                  ]),
                ),
              );
            },
          );
        }),
      ])),
    const SizedBox(height: 16),
    panel(Row(children: [
      const Icon(Icons.info_outline, color: Colors.blueGrey),
      const SizedBox(width: 10),
      Expanded(child: Text(tr('Select a proxy before connecting, or switch servers instantly while the tunnel is running.',
        'پیش از اتصال سرور را انتخاب کنید؛ هنگام فعال‌بودن تونل نیز می‌توانید فوراً سرور را تغییر دهید.'),
        style: const TextStyle(fontSize: 12, color: Colors.blueGrey))),
    ])),
  ]);

  String _savedProfileFlag(Map<String, String> profile) {
    final content = profile['content'] ?? '';
    final format = profile['format'] ?? 'yaml';
    try {
      if (format == 'links' || format == 'subscription') {
        final links = _normalizeShareLinkSubscription(content);
        if (links != null) {
          for (final line in links.split('\n')) {
            final uri = Uri.tryParse(line.trim());
            final label = uri?.fragment.isNotEmpty == true ? Uri.decodeComponent(uri!.fragment) : (profile['name'] ?? '');
            final country = _countryFromConfigName(label);
            if (country != null) return _flagEmoji(country);
          }
        }
      } else if (format != 'conf') {
        final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
        final configs = _extractConfigurations(decoded);
        if (configs.isNotEmpty) {
          final country = configs.first['country'] ?? _countryFromConfigName(profile['name'] ?? '');
          return _flagEmoji(country);
        }
      }
    } catch (_) {}
    return _flagEmoji(_countryFromConfigName(profile['name'] ?? ''));
  }

  Future<void> _pingSavedProfile(Map<String, String> profile) async {
    final content = profile['content'];
    if (content == null || content.isEmpty || _savedProfilePingsInProgress.contains(content)) return;
    setState(() { _savedProfilePingsInProgress.add(content); _savedProfilePingResults[content] = tr('Testing…', 'در حال تست…'); });
    try {
      final servers = await SingBox.instance.importServerConfigs(content);
      if (servers.isEmpty) throw const FormatException('No supported proxy servers found.');
      var completed = 0;
      var online = 0;
      int? bestPing;
      await for (final result in SingBox.instance.pingServers(servers, concurrency: 4, timeout: const Duration(seconds: 8))) {
        completed++;
        if (result.success) {
          online++;
          if (bestPing == null || result.ping < bestPing) bestPing = result.ping;
        }
        if (mounted) setState(() => _savedProfilePingResults[content] = bestPing == null
            ? '${online}/${completed} ${tr('online', 'متصل')}'
            : '${bestPing} ms · ${online}/${completed}');
      }
      if (mounted) setState(() => _savedProfilePingResults[content] = online == 0
          ? tr('Failed', 'ناموفق') + ' · 0/${servers.length}'
          : '${bestPing} ms · ${online}/${servers.length}');
    } catch (error) {
      if (mounted) setState(() => _savedProfilePingResults[content] = tr('Ping failed', 'پینگ ناموفق'));
      _recordLog('WARNING', 'Saved profile ping failed: ' + error.toString());
    } finally {
      if (mounted) setState(() => _savedProfilePingsInProgress.remove(content));
    }
  }

  Future<void> _pingAllSavedProfiles() async {
    if (_pingingAllSavedProfiles || _savedProfiles.isEmpty) return;
    setState(() => _pingingAllSavedProfiles = true);
    try {
      for (final profile in List<Map<String, String>>.from(_savedProfiles)) {
        if (!mounted) return;
        await _pingSavedProfile(profile);
      }
      if (mounted) showPlusVpnMessage(tr('Ping completed for all saved profiles', 'پینگ همه پروفایل‌ها انجام شد'));
    } finally {
      if (mounted) setState(() => _pingingAllSavedProfiles = false);
    }
  }

  Future<void> _handleSavedProfileAction(Map<String, String> profile, int action) async {
    if (action == 5) { await _moveProfileToGroup(profile); return; }
    final active = profile['content'] == _profileContent;
    if (action == 9) {
      if (active) {
        await _handleProfileAction(9);
      } else {
        await _deleteSavedProfile(profile);
      }
      return;
    }
    if (!active) {
      if (connected) {
        showPlusVpnMessage(tr('Disconnect before using actions on another profile', 'برای اجرای عملیات روی پروفایل دیگر ابتدا اتصال را قطع کنید'));
        return;
      }
      await _switchSavedProfile(profile);
    }
    if (mounted) await _handleProfileAction(action);
  }
  Widget _savedProfilesPanel() => panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [
      Expanded(child: heading(Icons.folder_copy_outlined, tr('All saved profiles', 'همه پروفایل‌های ذخیره‌شده'))),
      OutlinedButton.icon(
        onPressed: _savedProfiles.isEmpty || _pingingAllSavedProfiles ? null : _pingAllSavedProfiles,
        icon: _pingingAllSavedProfiles ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_ping, size: 17),
        label: Text(tr('Ping all', 'پینگ همه')),
      ),
    ]),
    const SizedBox(height: 8),
    if (_savedProfiles.isEmpty)
      Text(tr('No manually saved profiles yet', 'هنوز پروفایل دستی ذخیره نشده است'), style: const TextStyle(color: Colors.blueGrey, fontSize: 12))
    else
      ..._savedProfiles.map((profile) {
        final content = profile['content'] ?? '';
        final active = content == _profileContent;
        final pingingThisProfile = _savedProfilePingsInProgress.contains(content);
        final busy = pingingThisProfile || _pingingAllSavedProfiles;
        final configs = _savedProfilePingResults[content] ?? tr('Not tested', 'تست نشده');
        return Container(
          margin: const EdgeInsets.only(top: 7),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
          decoration: BoxDecoration(color: active ? const Color(0xFFF0F3FF) : const Color(0xFFF7F8FB), borderRadius: BorderRadius.circular(13), border: Border.all(color: active ? const Color(0xFF526DDB) : const Color(0xFFE7EAF0))),
          child: Row(children: [
            CountryFlag(emoji: _savedProfileFlag(profile), width: 35, height: 24),
            const SizedBox(width: 9),
            Expanded(child: InkWell(
              onTap: active || connected ? null : () => _switchSavedProfile(profile),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(profile['name'] ?? tr('Saved profile', 'پروفایل ذخیره‌شده'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text('${profile['group'] == null ? '' : '${profile['group']} · '}${profile['format'] == 'subscription' ? tr('Subscription · Multiple servers', 'اشتراک · چند سرور') : profile['format'] == 'links' ? tr('Single proxy config', 'کانفیگ تکی پروکسی') : profile['format'] == 'conf' ? 'WireGuard' : profile['format'] == 'json' ? 'sing-box JSON' : 'YAML'}  •  $configs', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
              ]),
            )),
            if (active) const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.check_circle, color: Color(0xFF16A765), size: 17)),
            IconButton(
              tooltip: tr('Ping this profile', 'پینگ این پروفایل'),
              visualDensity: VisualDensity.compact,
              onPressed: busy ? null : () => _pingSavedProfile(profile),
              icon: pingingThisProfile ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_ping, size: 19, color: Color(0xFF526DDB)),
            ),
            PopupMenuButton<int>(
              tooltip: tr('Profile actions', 'عملیات پروفایل'),
              constraints: const BoxConstraints(minWidth: 0, maxWidth: 230),
              onSelected: (action) => _handleSavedProfileAction(profile, action),
              itemBuilder: (_) => [
                _profileMenuItem(0, Icons.share, 'اشتراک‌گذاری', 'Share'),
                _profileMenuItem(1, Icons.qr_code, 'اشتراک‌گذاری از طریق QR', 'Share via QR'),
                _profileMenuItem(2, Icons.link, 'کپی لینک اشتراک', 'Copy subscription link'),
                _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
                _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
                _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to Group'),
                _profileMenuItem(6, Icons.file_upload_outlined, 'خروجی به عنوان فایل', 'Export as file'),
                _profileMenuItem(7, Icons.network_ping, 'پینگ TCP', 'TCP ping'),
                _profileMenuItem(8, Icons.timer_outlined, 'تأخیر واقعی', 'Real delay'),
                const PopupMenuItem<int>(enabled: false, height: 1, padding: EdgeInsets.zero, child: Divider(height: 1, thickness: 1, color: Color(0xFFED1844))),
                _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
              ],
              icon: const Icon(Icons.more_vert, size: 21),
            ),
          ]),
        );
      }),
  ]));

  Widget _profilesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [
      Expanded(child: Text('${_savedProfiles.length} ${tr('saved profiles', 'پروفایل ذخیره‌شده')}', style: const TextStyle(color: Colors.blueGrey))),
      FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.add, size: 18), label: Text(tr('Add', 'افزودن'))),
    ]),
    const SizedBox(height: 8),
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 12),
    _savedProfilesPanel(),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: _showAddProfileOptions, icon: const Icon(Icons.add),
          label: Text(tr('Import profile','وارد کردن پروفایل'))))
    else ...[
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 48, height: 48,
            decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(15)),
            child: const Icon(Icons.insert_drive_file_outlined, color: Color(0xFF526DDB), size: 26)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(selectedProfile, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text(tr('Imported profile','پروفایل واردشده'), style: const TextStyle(color: Colors.blueGrey, fontSize: 12)),
          ])),
          profileMenu(),
        ]),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(child: _statTile(tr('Configurations','کانفیگ‌ها'), _configurations.length.toString(), Icons.dns_outlined)),
          const SizedBox(width: 10),
          Expanded(child: _statTile(tr('Format','فرمت'), _profileFormat.toUpperCase(), Icons.code)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: OutlinedButton.icon(onPressed: _editProfile, icon: const Icon(Icons.edit_outlined),
            label: Text(tr('Edit','ویرایش')))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton.icon(onPressed: _exportProfile, icon: const Icon(Icons.file_download_outlined),
            label: Text(tr('Export','خروجی')))),
        ]),
      ])),
      const SizedBox(height: 16),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.hub_outlined, tr('Proxy Group', 'گروه‌های پروکسی')),
        const SizedBox(height: 10),
        if (_extractProxyGroups(_profileContent!, _profileFormat).isEmpty)
          Text(tr('No proxy groups declared in this profile', 'در این پروفایل گروه پروکسی تعریف نشده است'),
            style: const TextStyle(color: Colors.blueGrey, fontSize: 12))
        else
          ..._extractProxyGroups(_profileContent!, _profileFormat).map((group) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFFF3F5FF), borderRadius: BorderRadius.circular(16)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.hub_outlined, color: Color(0xFF526DDB)),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(group['name']!, style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(group['type']!.toUpperCase(), style: const TextStyle(fontSize: 10, color: Colors.blueGrey)),
                  if (group['members']!.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(group['members']!, style: const TextStyle(fontSize: 12), maxLines: 3, overflow: TextOverflow.ellipsis),
                  ],
                ])),
              ]),
            ),
          )),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.hub_outlined, tr('Active engine groups', 'گروه‌های فعال موتور')),
        const SizedBox(height: 8),
        if (!connected || _liveGroups.isEmpty)
          Text(tr('Live group selection appears after the sing-box tunnel starts.', 'انتخاب گروه زنده پس از راه‌اندازی تونل sing-box نمایش داده می‌شود.'),
            style: const TextStyle(fontSize: 12, color: Colors.blueGrey))
        else
          ..._liveGroups.map((group) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${group.tag} • ${group.type.toUpperCase()}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: group.items.map((item) =>
                ChoiceChip(
                  label: Text('${item.tag}${item.urlTestDelay == null ? '' : ' • ${item.urlTestDelay} ms'}'),
                  selected: group.selected == item.tag,
                  onSelected: group.selectable && connected ? (_) async {
                    try {
                      await SingBox.instance.selectOutbound(group.tag, item.tag);
                      _recordLog('INFO', 'Selected ${item.tag} in proxy group ${group.tag}');
                    } catch (error) {
                      _recordLog('ERROR', 'Proxy group selection failed: $error');
                      if (mounted) showPlusVpnMessage(error.toString());
                    }
                  } : null,
                )).toList()),
            ]),
          )),
      ])),
    ],
  ]);

  Future<void> _showDnsSettingsDialog() async {
    if (!SingBox.instance.isInitialized) {
      showPlusVpnMessage(tr('VPN core is not ready yet', 'هسته VPN هنوز آماده نیست'));
      return;
    }
    try {
      final rules = await SingBox.instance.getRoutingRules();
      final dnsController = TextEditingController(text: rules.dnsServers.join('; '));
      final proxyDomainsController = TextEditingController(text: rules.proxyDomains.join('; '));
      final bypassDomainsController = TextEditingController(text: rules.bypassDomains.join('; '));
      final bypassSubnetsController = TextEditingController(text: rules.bypassSubnets.join('; '));
      final proxySubnetsController = TextEditingController(text: rules.proxySubnets.join('; '));
      var blockAds = rules.blockAds;
      var bypassLan = rules.bypassLan;
      var mode = rules.mode;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(tr('DNS & Routing', 'DNS و مسیریابی')),
            content: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('DNS servers (separate with semicolons)', 'سرورهای DNS (با نقطه‌ویرگول جدا کنید)')),
                const SizedBox(height: 8),
                TextField(controller: dnsController, minLines: 2, maxLines: 4,
                  decoration: const InputDecoration(hintText: 'tls://1.1.1.1; https://dns.google/dns-query', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Domains always routed through VPN', 'دامنه‌هایی که همیشه از VPN عبور می‌کنند')),
                const SizedBox(height: 6),
                TextField(controller: proxyDomainsController, minLines: 1, maxLines: 3,
                  decoration: const InputDecoration(hintText: 'example.com; *.example.org', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Domains bypassing VPN', 'دامنه‌هایی که VPN را دور می‌زنند')),
                const SizedBox(height: 6),
                TextField(controller: bypassDomainsController, minLines: 1, maxLines: 3,
                  decoration: const InputDecoration(hintText: 'local.example; intranet.local', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Local subnets bypassing VPN', 'زیرشبکه‌های محلی خارج از VPN')),
                const SizedBox(height: 6),
                TextField(controller: bypassSubnetsController, minLines: 1, maxLines: 2,
                  decoration: const InputDecoration(hintText: '192.168.1.0/24; 10.0.0.0/8', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                Text(tr('Subnets always routed through VPN', 'زیرشبکه‌هایی که همیشه از VPN عبور می‌کنند')),
                const SizedBox(height: 6),
                TextField(controller: proxySubnetsController, minLines: 1, maxLines: 2,
                  decoration: const InputDecoration(hintText: '203.0.113.0/24', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                DropdownButtonFormField<SingBoxRoutingMode>(
                  value: mode,
                  decoration: InputDecoration(labelText: tr('Routing mode', 'حالت مسیریابی')),
                  items: [
                    DropdownMenuItem(value: SingBoxRoutingMode.proxyAll, child: Text(tr('Proxy all by default', 'پروکسی برای همه به‌صورت پیش‌فرض'))),
                    DropdownMenuItem(value: SingBoxRoutingMode.proxyListed, child: Text(tr('Proxy listed domains only', 'فقط دامنه‌های فهرست‌شده از پروکسی'))),
                  ],
                  onChanged: (value) => setDialogState(() => mode = value ?? mode),
                ),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('Bypass local network', 'عبور مستقیم شبکه محلی')), value: bypassLan, onChanged: (v) => setDialogState(() => bypassLan = v)),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr('Block ads with engine rules', 'مسدودسازی تبلیغات با قوانین موتور')), value: blockAds, onChanged: (v) => setDialogState(() => blockAds = v)),
              ],
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'لغو'))),
              FilledButton(onPressed: () async {
                List<String> splitValues(String value) => value
                    .split(RegExp(r'[;,\r\n]+'))
                    .map((item) => item.trim())
                    .where((item) => item.isNotEmpty)
                    .toSet()
                    .toList();
                final servers = splitValues(dnsController.text);
                try {
                  await SingBox.instance.saveRoutingRules(rules.copyWith(
                    dnsServers: servers,
                    proxyDomains: splitValues(proxyDomainsController.text),
                    bypassDomains: splitValues(bypassDomainsController.text),
                    bypassSubnets: splitValues(bypassSubnetsController.text),
                    proxySubnets: splitValues(proxySubnetsController.text),
                    mode: mode,
                    bypassLan: bypassLan,
                    blockAds: blockAds,
                  ));
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  showPlusVpnMessage(tr('DNS and routing settings saved', 'تنظیمات DNS و مسیریابی ذخیره شد'));
                } catch (error) {
                  showPlusVpnMessage(tr('Could not save settings: ', 'ذخیره تنظیمات ممکن نشد: ') + error.toString());
                }
              }, child: Text(tr('Save', 'ذخیره'))),
            ],
          ),
        ),
      );
      dnsController.dispose();
      proxyDomainsController.dispose();
      bypassDomainsController.dispose();
      bypassSubnetsController.dispose();
      proxySubnetsController.dispose();
    } catch (error) {
      showPlusVpnMessage(tr('Could not load routing settings: ', 'بارگیری تنظیمات مسیریابی ممکن نشد: ') + error.toString());
    }
  }

  Widget _toolsTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _sectionHeader(Icons.handyman_outlined, tr('Tools', 'ابزارها'),
      tr('Settings, diagnostics and network utilities', 'تنظیمات، عیب‌یابی و ابزارهای شبکه')),
    const SizedBox(height: 16),
    _toolsGroup(tr('Traffic & diagnostics', 'ترافیک و عیب‌یابی'), [
      _toolTile(Icons.receipt_long, tr('Logs', 'گزارش‌ها'), tr('All events, warnings and errors', 'همه رویدادها، هشدارها و خطاها'), _showLogsDialog),
      _toolTile(Icons.swap_vert, tr('Requests', 'درخواست‌ها'), tr('Inspect active and recent network connections', 'مشاهده اتصال‌های فعال و اخیر شبکه'), _showConnectionsDialog),
      _toolTile(Icons.memory, tr('Resources', 'منابع'), tr('Refresh routing rule-sets and inspect update results', 'به‌روزرسانی منابع قوانین مسیریابی و مشاهده نتیجه'), _refreshRuleResources),
      _toolTile(Icons.pie_chart_outline, tr('Traffic usage', 'مصرف ترافیک'), tr('Live upload, download and session totals', 'آمار زنده ارسال، دریافت و مصرف نشست'), _showTrafficUsageDialog),
    ]),
    _toolsGroup(tr('Dashboard extras', 'امکانات تکمیلی داشبورد'), [
      _toolTile(Icons.description_outlined, tr('Profile & import', 'پروفایل و واردکردن'), tr('Current profile, profile actions and configuration counts', 'پروفایل فعلی، عملیات پروفایل و تعداد کانفیگ‌ها'), () => _showDashboardQuickSheet(profiles: true)),
      _toolTile(Icons.speed, tr('Network speed', 'سرعت شبکه'), tr('Live upload and download graphs and totals', 'نمودار زنده و مجموع ارسال و دریافت'), _showTrafficUsageDialog),
      _toolTile(Icons.alt_route, tr('Outbound mode', 'حالت خروجی'), tr('Rule, Global or Direct mode', 'حالت قوانین، جهانی یا مستقیم'), () => showDialog<void>(context: context, builder: (ctx) => AlertDialog(title: Text(tr('Outbound mode', 'حالت خروجی')), content: Column(mainAxisSize: MainAxisSize.min, children: [ListTile(title: Text(tr('Rule', 'قوانین')), onTap: () { Navigator.pop(ctx); _setClashMode('Rule'); }), ListTile(title: Text(tr('Global', 'جهانی')), onTap: () { Navigator.pop(ctx); _setClashMode('Global'); }), ListTile(title: Text(tr('Direct', 'مستقیم')), onTap: () { Navigator.pop(ctx); _setClashMode('Direct'); })])))),
    ]),
    _toolsGroup(tr('Core', 'هسته شبکه'), [
      _toolTile(Icons.vpn_key, tr('Network', 'شبکه'), tr('Engine version and Android VPN system options', 'نسخه موتور و گزینه‌های سیستمی VPN اندروید'), _showNetworkSettingsDialog),
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), _showDnsSettingsDialog),
      _toolTile(Icons.admin_panel_settings, tr('Access control', 'کنترل دسترسی'), tr('Choose Android apps routed through the VPN', 'انتخاب برنامه‌های اندرویدی عبوری از VPN'), _showAppAccessControlDialog),
          ]),
    _toolsGroup(tr('Settings', 'تنظیمات'), [
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
            _toolTile(Icons.backup_outlined, tr('Backup and restore', 'پشتیبان‌گیری و بازیابی'), tr('Export or restore profiles, language and routing rules', 'خروجی و بازیابی پروفایل‌ها، زبان و قوانین مسیریابی'), _showBackupRestoreDialog),
      _toolTile(Icons.palette_outlined, tr('Color palette', 'ترکیب رنگ'), tr('Cold, warm or mixed colors', 'رنگ‌های سرد، گرم یا ترکیبی'), _showAppearanceSettingsDialog, trailing: Text(_paletteLabel(), style: const TextStyle(fontWeight: FontWeight.w700))),
      _toolTile(Icons.dark_mode_outlined, tr('Appearance mode', 'حالت نمایش'), tr('Light, dark or follow system', 'روشن، تاریک یا مطابق سیستم'), _showAppearanceSettingsDialog, trailing: Text(_themeModeLabel(), style: const TextStyle(fontWeight: FontWeight.w700))),
      _toolTile(Icons.settings_outlined, tr('General', 'عمومی'), tr('Notification permission and system VPN preferences', 'مجوز اعلان و تنظیمات سیستمی VPN'), _showGeneralSettingsDialog),
            _toolTile(Icons.developer_mode, tr('Developer mode', 'حالت توسعه‌دهنده'), tr('Core version, platform details and generated config status', 'نسخه هسته، اطلاعات پلتفرم و وضعیت پیکربندی'), _showDeveloperInfoDialog),
    ]),
    _toolsGroup(tr('Other', 'سایر'), [
      _toolTile(Icons.gavel, tr('Disclaimer', 'سلب مسئولیت'), tr('Privacy, security and usage notice', 'اطلاعیه حریم خصوصی، امنیت و استفاده'), () => _showToolDetails('Disclaimer', 'سلب مسئولیت', 'PlusVPN is a client interface in development. VPN protection depends on a working native tunnel; do not assume traffic is protected while the engine is unavailable.', 'PlusVPN در حال توسعه است. حفاظت VPN به تونل بومی فعال وابسته است؛ تا زمان در دسترس نبودن موتور، ترافیک را محافظت‌شده فرض نکنید.')),
      _toolTile(Icons.info_outline, tr('About', 'درباره'), tr('Version and project status', 'نسخه و وضعیت پروژه'), () => _showToolDetails('About PlusVPN', 'درباره PlusVPN', 'PlusVPN Flutter client using the sing-box engine for VPN connectivity, routing, proxy groups, traffic statistics and diagnostics.', 'کلاینت Flutter پروژه PlusVPN با موتور sing-box برای اتصال VPN، مسیریابی، گروه‌های پروکسی، آمار ترافیک و عیب‌یابی.')),
    ]),
  ]);

  String _paletteLabel() {
    final value = appPaletteNotifier.value;
    return value == 'rose' ? tr('Rose', 'رز') : value == 'warm' ? tr('Warm', 'گرم') : value == 'mixed' ? tr('Mixed', 'ترکیبی') : tr('Cold', 'سرد');
  }

  String _themeModeLabel() => switch (appThemeModeNotifier.value) {
    ThemeMode.light => tr('Light', 'روشن'),
    ThemeMode.dark => tr('Dark', 'تاریک'),
    _ => tr('System', 'سیستم'),
  };

  Future<void> _showAppearanceSettingsDialog() async {
    var palette = appPaletteNotifier.value;
    var mode = appThemeModeNotifier.value;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(tr('Appearance', 'ظاهر برنامه')),
          content: SizedBox(
            width: 340,
            child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Color combination', 'ترکیب رنگ'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'harmony',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Harmonized — cool, warm and neutral', 'هماهنگ — سرد، گرم و خنثی')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFF153B46), Color(0xFFD9C9B9), Color(0xFF4B91B8), Color(0xFF142F45), Color(0xFFE16B72)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'ocean',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Ocean — selected palette', 'اقیانوسی — پالت انتخابی شما')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFF07333D), Color(0xFF7EB3CC), Color(0xFFB7D1E6), Color(0xFF418FA9), Color(0xFF9EAFC8)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'rose',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Rose — selected palette', 'رز — پالت انتخابی شما')),
                  subtitle: Row(children: [
                    for (final color in const [Color(0xFFE91D44), Color(0xFFFAFAFA), Color(0xFF982E44), Color(0xFFF68CA7), Color(0xFFC3949D)])
                      Container(width: 25, height: 25, margin: const EdgeInsetsDirectional.only(end: 7), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.black12))),
                  ]),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'cold',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Cold — blue, teal, violet', 'سرد — آبی، فیروزه‌ای، بنفش')),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'warm',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Warm — red, orange, amber', 'گرم — قرمز، نارنجی، کهربایی')),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'mixed',
                  groupValue: palette,
                  onChanged: (v) => setDialogState(() => palette = v ?? palette),
                  title: Text(tr('Mixed — cool and warm', 'ترکیبی — سرد و گرم')),
                ),
                const Divider(height: 24),
                Text(tr('Display mode', 'حالت نمایش'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.light,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('White', 'سفید')),
                ),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.dark,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('Black', 'سیاه')),
                ),
                RadioListTile<ThemeMode>(
                  contentPadding: EdgeInsets.zero,
                  value: ThemeMode.system,
                  groupValue: mode,
                  onChanged: (v) => setDialogState(() => mode = v ?? mode),
                  title: Text(tr('Auto', 'خودکار')),
                ),
              ],
            )),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(tr('Cancel', 'لغو'))),
            FilledButton(
              onPressed: () async {
                appPaletteNotifier.value = palette;
                appThemeModeNotifier.value = mode;
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('plusvpn.appearance.palette', palette);
                await prefs.setString('plusvpn.appearance.mode', mode == ThemeMode.light ? 'light' : mode == ThemeMode.dark ? 'dark' : 'system');
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                if (mounted) setState(() {});
              },
              child: Text(tr('Apply', 'اعمال')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolsGroup(String title, List<Widget> items) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(left: 12, bottom: 10), child: Text(title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF6B4E54)))),
      panel(Column(children: items)),
    ]),
  );

  void _showTrafficUsageDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => StreamBuilder<SingBoxConnectionStats>(
        stream: SingBox.instance.watchConnectionStats(),
        builder: (context, snapshot) {
          final stats = snapshot.data ?? _liveStats;
          return AlertDialog(
            title: Text(tr('Live traffic usage', 'مصرف زنده ترافیک')),
            content: SizedBox(
              width: 360,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                _statTile(tr('Upload speed', 'سرعت ارسال'), _formatTrafficRate(stats?.uploadSpeed ?? 0), Icons.arrow_upward),
                const SizedBox(height: 8),
                _statTile(tr('Download speed', 'سرعت دریافت'), _formatTrafficRate(stats?.downloadSpeed ?? 0), Icons.arrow_downward),
                const SizedBox(height: 8),
                _statTile(tr('Uploaded total', 'مجموع ارسال'), _formatTrafficTotal(stats?.uploadTotal ?? 0), Icons.upload),
                const SizedBox(height: 8),
                _statTile(tr('Downloaded total', 'مجموع دریافت'), _formatTrafficTotal(stats?.downloadTotal ?? 0), Icons.download),
                const SizedBox(height: 8),
                _statTile(tr('Session duration', 'مدت نشست'), _formatSessionDuration(stats?.duration), Icons.timer_outlined),
                if (!connected) Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(tr('Connect to start live traffic measurement.', 'برای شروع اندازه‌گیری زنده ترافیک، VPN را وصل کنید.'),
                    style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                ),
              ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
          );
        },
      ),
    );
  }

  Future<void> _showNetworkSettingsDialog() async {
    try {
      final platform = await SingBox.instance.getPlatformVersion() ?? 'Unknown';
      final core = await SingBox.instance.getSingBoxVersion();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Network engine', 'هسته شبکه')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Platform: $platform'),
            const SizedBox(height: 6),
            Text('sing-box: $core'),
            const SizedBox(height: 12),
            Text(tr('DNS and routing rules are configured in the DNS section. Android always-on VPN and kill-switch options are managed by the system.', 'قوانین DNS و مسیریابی در بخش DNS تنظیم می‌شوند. گزینه‌های Always-on VPN و Kill Switch اندروید از تنظیمات سیستم مدیریت می‌شوند.')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            FilledButton(onPressed: () async {
              Navigator.pop(ctx);
              await SingBox.instance.openVpnSettings();
            }, child: Text(tr('System VPN settings', 'تنظیمات VPN سیستم'))),
          ],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not read network engine information: $error', 'خواندن اطلاعات هسته شبکه ممکن نشد: $error'));
    }
  }

  Future<void> _showDeveloperInfoDialog() async {
    try {
      final core = await SingBox.instance.getSingBoxVersion();
      final platform = await SingBox.instance.getPlatformVersion() ?? 'Unknown';
      final config = await SingBox.instance.getLastConfig();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Developer diagnostics', 'عیب‌یابی توسعه‌دهنده')),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('sing-box: $core'),
              Text('Platform: $platform'),
              Text('Tunnel initialized: ' + SingBox.instance.isInitialized.toString()),
              Text('Tunnel connected: ' + SingBox.instance.isConnected.toString()),
              Text('Last generated config: ' + (config == null ? 'not available' : config.length.toString() + ' characters')),
              const SizedBox(height: 10),
              Text(tr('Use Logs to inspect detailed engine and application events.', 'برای مشاهده جزئیات رویدادهای موتور و برنامه، بخش گزارش‌ها را باز کنید.')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            FilledButton(onPressed: () { Navigator.pop(ctx); _showLogsDialog(); },
              child: Text(tr('Open logs', 'مشاهده گزارش‌ها'))),
          ],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Developer diagnostics failed: $error', 'عیب‌یابی توسعه‌دهنده ناموفق بود: $error'));
    }
  }

  Future<void> _showGeneralSettingsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('General settings', 'تنظیمات عمومی')),
        content: Text(tr('Language is controlled by the Language setting. Notification permission and Android always-on VPN are managed through the system.', 'زبان از گزینه زبان تغییر می‌کند. مجوز اعلان و Always-on VPN اندروید از طریق سیستم مدیریت می‌شوند.')),
        actions: [
          TextButton(onPressed: () async {
            Navigator.pop(ctx);
            final granted = await SingBox.instance.requestNotificationPermission();
            if (mounted) showPlusVpnMessage(granted
                ? tr('Notification permission granted', 'مجوز اعلان داده شد')
                : tr('Notification permission was not granted', 'مجوز اعلان داده نشد'));
          }, child: Text(tr('Notification permission', 'مجوز اعلان'))),
          FilledButton(onPressed: () async {
            Navigator.pop(ctx);
            await SingBox.instance.openVpnSettings();
          }, child: Text(tr('System VPN settings', 'تنظیمات VPN سیستم'))),
        ],
      ),
    );
  }

  void _showConnectionsDialog() {
    if (!connected) {
      showPlusVpnMessage(tr('Connect the VPN to inspect live connections', 'برای مشاهده اتصال‌های زنده ابتدا VPN را وصل کنید'));
      return;
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => StreamBuilder<List<SingBoxConnection>>(
        stream: SingBox.instance.watchConnections(),
        builder: (context, snapshot) {
          final connections = snapshot.data ?? const <SingBoxConnection>[];
          return AlertDialog(
            title: Text(tr('Live connections', 'اتصال‌های زنده')),
            content: SizedBox(
              width: 480,
              height: 420,
              child: snapshot.hasError
                  ? Text(snapshot.error.toString())
                  : connections.isEmpty
                      ? Center(child: Text(tr('No connections reported by the core', 'موتور اتصالی گزارش نکرده است')))
                      : ListView.separated(
                          itemCount: connections.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) => ListTile(
                            dense: true,
                            leading: const Icon(Icons.swap_horiz, color: Color(0xFF526DDB)),
                            title: Text(connections[i].toString(), style: const TextStyle(fontSize: 11)),
                          ),
                        ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
          );
        },
      ),
    );
  }

  Future<void> _refreshRuleResources() async {
    try {
      showPlusVpnMessage(tr('Updating routing resources…', 'در حال به‌روزرسانی منابع مسیریابی…'));
      final statuses = await SingBox.instance.updateRuleSets(force: true);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Routing resources', 'منابع مسیریابی')),
          content: SizedBox(
            width: 440,
            height: 360,
            child: statuses.isEmpty
                ? Text(tr('No rule-set resources are configured in the current profile.', 'در پروفایل فعلی منبع rule-set تنظیم نشده است.'))
                : ListView.builder(
                    itemCount: statuses.length,
                    itemBuilder: (_, i) => ListTile(
                      leading: const Icon(Icons.storage),
                      title: Text(statuses[i].toString(), style: const TextStyle(fontSize: 12)),
                    ),
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
        ),
      );
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Resource update failed: $error', 'به‌روزرسانی منابع ناموفق بود: $error'));
    }
  }

  static const MethodChannel _appRoutingChannel = MethodChannel('plusvpn/app_routing');
  static const String _appRoutingModeKey = 'plusvpn.app_routing.mode.v1';
  static const String _appRoutingPackagesKey = 'plusvpn.app_routing.packages.v1';

  Future<void> _showAppAccessControlDialog() async {
    if (!Platform.isAndroid) {
      showPlusVpnMessage(tr('Per-app VPN routing is available on Android only', 'مسیریابی برنامه‌ای فقط در اندروید در دسترس است'));
      return;
    }
    try {
      var showSystemApps = false;
      List<Map> installed = await _appRoutingChannel.invokeListMethod<Map>('getLaunchableApps', {'includeSystem': showSystemApps}) ?? [];
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getStringList(_appRoutingPackagesKey) ?? [];
      var bypassMode = preferences.getBool(_appRoutingModeKey) ?? false;
      final selected = saved.toSet();
      final searchController = TextEditingController();
      if (!mounted) { searchController.dispose(); return; }
      final result = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(tr('Split tunneling · Apps', 'اسپلیت تونل · برنامه‌ها')),
            content: SizedBox(
              width: MediaQuery.sizeOf(ctx).width >= 600 ? 560 : MediaQuery.sizeOf(ctx).width * .94,
              height: MediaQuery.sizeOf(ctx).height * .82,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Choose exactly which installed apps use or bypass the VPN. This is Android per-app routing; it does not change domain or IP routing rules.', 'دقیقاً تعیین کنید کدام برنامه‌های نصب‌شده از VPN عبور کنند یا آن را دور بزنند. این تنظیم مسیریابی برنامه‌ای اندروید است و قوانین دامنه/IP را تغییر نمی‌دهد.')),
                  const SizedBox(height: 12),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: false, label: Text(tr('Selected apps use VPN', 'فقط انتخاب‌شده‌ها از VPN'))),
                      ButtonSegment(value: true, label: Text(tr('Selected apps bypass VPN', 'انتخاب‌شده‌ها خارج از VPN'))),
                    ],
                    selected: {bypassMode},
                    onSelectionChanged: (value) => setDialogState(() => bypassMode = value.first),
                  ),
                  const SizedBox(height: 8),
                  Text(bypassMode
                    ? tr('All other apps use VPN. Checked apps connect directly.', 'همهٔ برنامه‌های دیگر از VPN عبور می‌کنند؛ برنامه‌های تیک‌خورده مستقیم وصل می‌شوند.')
                    : tr('Only checked apps use VPN. All other apps connect directly.', 'فقط برنامه‌های تیک‌خورده از VPN عبور می‌کنند؛ بقیه مستقیم وصل می‌شوند.'),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(tr('Show system apps', 'نمایش برنامه‌های سیستمی')),
                    subtitle: Text(tr('Include launchable Android system apps in this list', 'برنامه‌های سیستمی قابل اجرا را هم به فهرست اضافه کن')),
                    value: showSystemApps,
                    onChanged: (value) async {
                      showSystemApps = value;
                      final refreshed = await _appRoutingChannel.invokeListMethod<Map>('getLaunchableApps', {'includeSystem': value}) ?? [];
                      setDialogState(() {
                        installed = refreshed;
                        final visiblePackages = installed.map((a) => a['packageName'] as String).toSet();
                        selected.removeWhere((p) => !visiblePackages.contains(p));
                      });
                    },
                  ),
                  TextField(
                    controller: searchController,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: tr('Search app name or package', 'جستجوی نام برنامه یا شناسه بسته'),
                      suffixIcon: searchController.text.isEmpty ? null : IconButton(icon: const Icon(Icons.clear), onPressed: () { searchController.clear(); setDialogState(() {}); }),
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    TextButton(onPressed: () => setDialogState(() => selected.addAll(installed.map((a) => a['packageName'] as String))), child: Text(tr('Select all', 'انتخاب همه'))),
                    TextButton(onPressed: () => setDialogState(selected.clear), child: Text(tr('Clear', 'پاک کردن انتخاب'))),
                    const Spacer(),
                    Text('${selected.length}/${installed.length}'),
                  ]),
                  const Divider(height: 1),
                  Expanded(child: Builder(builder: (_) {
                    final query = searchController.text.trim().toLowerCase();
                    final filteredApps = installed.where((app) {
                      final label = (app['label'] as String? ?? '').toLowerCase();
                      final packageName = (app['packageName'] as String? ?? '').toLowerCase();
                      return query.isEmpty || label.contains(query) || packageName.contains(query);
                    }).toList();
                    return ListView.builder(
                    itemCount: filteredApps.length,
                    itemBuilder: (_, i) {
                      final app = filteredApps[i];
                      final packageName = app['packageName'] as String;
                      final iconData = app['icon'] as String?;
                      return CheckboxListTile(
                        dense: true,
                        secondary: iconData != null && iconData.isNotEmpty
                            ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(base64Decode(iconData), width: 40, height: 40, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.apps)))
                            : const Icon(Icons.apps),
                        value: selected.contains(packageName),
                        title: Text(app['label'] as String? ?? packageName, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(packageName, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onChanged: (checked) => setDialogState(() {
                          if (checked == true) selected.add(packageName); else selected.remove(packageName);
                        }),
                      );
                    },
                  );
                  })),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel', 'انصراف'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Apply', 'اعمال'))),
            ],
          ),
        ),
      );
      searchController.dispose();
      if (result == true) {
        final installedPackages = installed.map((a) => a['packageName'] as String).toSet();
        final selectedPackages = selected.intersection(installedPackages);
        final vpnPackages = bypassMode
            ? installedPackages.difference(selectedPackages).toList()
            : selectedPackages.toList();
        if (vpnPackages.isEmpty) {
          showPlusVpnMessage(tr('At least one app must remain routed through VPN; the engine treats an empty allow-list as all apps.', 'حداقل یک برنامه باید از VPN عبور کند؛ موتور فهرست خالی را به معنی همهٔ برنامه‌ها می‌گیرد.'));
          return;
        }
        await SingBox.instance.setProxyApps(vpnPackages);
        await preferences.setBool(_appRoutingModeKey, bypassMode);
        await preferences.setStringList(_appRoutingPackagesKey, selectedPackages.toList());
        if (mounted) showPlusVpnMessage(tr('Android split-tunneling rules applied', 'قوانین اسپلیت تونل اندروید اعمال شد'));
      }
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Could not load installed apps or apply routing: $error', 'دریافت برنامه‌ها یا اعمال مسیریابی ناموفق بود: $error'));
    }
  }

  Future<void> _exportFullBackup() async {
    try {
      final rules = await SingBox.instance.exportRoutingRules();
      final payload = jsonEncode({
        'format': 'plusvpn-backup',
        'version': 1,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'persian': persian,
        'selectedProfile': selectedProfile,
        'profiles': _savedProfiles,
        'routingRules': jsonDecode(rules),
      });
      final path = await FilePicker.platform.saveFile(
        dialogTitle: tr('Export PlusVPN backup', 'خروجی پشتیبان PlusVPN'),
        fileName: 'plusvpn-backup.json',
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: Uint8List.fromList(utf8.encode(payload)),
      );
      if (path != null && mounted) showPlusVpnMessage(tr('Backup exported successfully', 'پشتیبان با موفقیت خروجی گرفته شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Backup export failed: $error', 'خروجی پشتیبان ناموفق بود: $error'));
    }
  }

  Future<void> _restoreFullBackup() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowedExtensions: ['json'], withData: true,
    );
    if (picked == null || picked.files.isEmpty || picked.files.single.bytes == null) return;
    try {
      final decoded = jsonDecode(utf8.decode(picked.files.single.bytes!));
      if (decoded is! Map || decoded['format'] != 'plusvpn-backup' ||
          decoded['version'] != 1 || decoded['profiles'] is! List ||
          decoded['routingRules'] is! Map) {
        throw const FormatException('This is not a supported PlusVPN backup.');
      }
      final restoredProfiles = <Map<String, String>>[];
      for (final item in decoded['profiles'] as List) {
        if (item is! Map || item['name'] is! String || item['format'] is! String || item['content'] is! String) {
          throw const FormatException('A saved profile in the backup is malformed.');
        }
        final record = {
          'name': item['name'] as String,
          'format': item['format'] as String,
          'content': item['content'] as String,
        };
        if (!_validateProfile(record['content']!, record['format']!)) {
          throw const FormatException('Invalid profile in backup.');
        }
        restoredProfiles.add(record);
      }
      await SingBox.instance.importRoutingRules(jsonEncode(decoded['routingRules']));
      _savedProfiles
        ..clear()
        ..addAll(restoredProfiles);
      final preferredName = decoded['selectedProfile'] is String ? decoded['selectedProfile'] as String : null;
      final selected = _savedProfiles.where((p) => p['name'] == preferredName).firstOrNull ??
          (_savedProfiles.isNotEmpty ? _savedProfiles.first : null);
      _runtimeServerConfigs = [];
      _activeConfigurationIndex = -1;
      if (mounted) setState(() {
        persian = decoded['persian'] == true;
        selectedProfile = selected?['name'] ?? tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileFormat = selected?['format'] ?? 'yaml';
        _profileContent = selected?['content'];
        hasProfile = selected != null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
        if (selected != null) _refreshConfigurations(_profileContent!, _profileFormat);
      });
      await _persistProfile();
      await _persistLanguage();
      if (mounted) showPlusVpnMessage(tr('Backup restored successfully', 'بازیابی پشتیبان با موفقیت انجام شد'));
    } catch (error) {
      if (mounted) showPlusVpnMessage(tr('Backup restore failed: $error', 'بازیابی پشتیبان ناموفق بود: $error'));
    }
  }

  void _showBackupRestoreDialog() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.file_upload_outlined), title: Text(tr('Export full backup', 'خروجی پشتیبان کامل')),
          subtitle: Text(tr('Profiles, language and routing rules', 'پروفایل‌ها، زبان و قوانین مسیریابی')),
          onTap: () { Navigator.pop(ctx); _exportFullBackup(); }),
        ListTile(leading: const Icon(Icons.file_download_outlined), title: Text(tr('Restore backup', 'بازیابی پشتیبان')),
          subtitle: Text(tr('Replace local profiles and routing settings', 'جایگزینی پروفایل‌ها و تنظیمات مسیریابی محلی')),
          onTap: () { Navigator.pop(ctx); _restoreFullBackup(); }),
      ])),
    );
  }

  void _showLogsDialog() {
    var filter = 0;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final entries = _runtimeLogs.where((e) =>
            filter == 0 ||
            (filter == 1 && e['level'] == 'ERROR') ||
            (filter == 2 && e['level'] == 'WARNING')).toList();
          return AlertDialog(
            title: Text(tr('Application logs', 'گزارش‌های برنامه')),
            content: SizedBox(
              width: 440,
              height: 390,
              child: Column(children: [
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(value: 0, label: Text(tr('All', 'همه')), icon: const Icon(Icons.list_alt)),
                    ButtonSegment(value: 1, label: Text(tr('Error', 'خطا')), icon: const Icon(Icons.error_outline)),
                    ButtonSegment(value: 2, label: Text(tr('Warning', 'هشدار')), icon: const Icon(Icons.warning_amber_outlined)),
                  ],
                  selected: {filter},
                  onSelectionChanged: (v) => setDialogState(() => filter = v.first),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: entries.isEmpty
                    ? Center(child: Text(tr('No matching logs yet', 'هنوز گزارشی مطابق فیلتر نیست')))
                    : ListView.separated(
                        itemCount: entries.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final e = entries[i];
                          final level = e['level'] ?? 'INFO';
                          final color = level == 'ERROR'
                            ? const Color(0xFFED1844)
                            : level == 'WARNING' ? const Color(0xFFE59A26) : const Color(0xFF526DDB);
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              level == 'ERROR' ? Icons.error_outline
                                : level == 'WARNING' ? Icons.warning_amber_outlined : Icons.info_outline,
                              color: color,
                            ),
                            title: Text(e['message'] ?? '', style: const TextStyle(fontSize: 12)),
                            subtitle: Text(e['time'] ?? '', style: const TextStyle(fontSize: 10)),
                          );
                        },
                      ),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: _exportLogs, child: Text(tr('Export TXT', 'خروجی TXT'))),
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن'))),
            ],
          );
        },
      ),
    );
  }

  void _showToolDetails(String titleEn, String titleFa, String bodyEn, String bodyFa) {
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr(titleEn, titleFa)),
      content: SingleChildScrollView(child: Text(tr(bodyEn, bodyFa))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
    ));
  }

  Widget _statTile(String label, String value, IconData icon) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(18)),
    child: Row(children: [
      Icon(icon, color: Theme.of(context).colorScheme.primary, size: 21),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
      ])),
    ]),
  );

  Widget _toolTile(IconData icon, String title, String subtitle, VoidCallback action, {Widget? trailing}) =>
    ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      leading: Container(width: 42, height: 42,
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: Theme.of(context).colorScheme.primary)),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget panel(Widget child) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(30),
      boxShadow: [BoxShadow(color: Colors.black.withOpacity(.05), blurRadius: 18, offset: const Offset(0,7))],
    ),
    child: child,
  );
  Widget dashboardPanel(Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border.all(
          color: scheme.outlineVariant.withOpacity(
            Theme.of(context).brightness == Brightness.dark ? .72 : .92,
          ),
          width: 1.25,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: scheme.shadow.withOpacity(
              Theme.of(context).brightness == Brightness.dark ? .20 : .075,
            ),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }
  Widget pill(String text, {Color color = const Color(0xFFE9ECFF)}) => Container(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)), child: Text(text, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)));
  Widget heading(IconData icon, String text) => Row(children: [Icon(icon, size: 19), const SizedBox(width: 8), Text(text, style: const TextStyle(fontSize: 17, height: 1.1, fontWeight: FontWeight.w700))]);
  String _formatTrafficRate(num value) => value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(2)} MB/s' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB/s' : '${value.toStringAsFixed(0)} B/s';
  String _formatTrafficTotal(num value) => value >= 1024 * 1024 * 1024 ? '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB' : value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(1)} MB' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB' : '${value.toStringAsFixed(0)} B';
  Widget speedCard(IconData icon, String text, {bool red = false, String value = '0 B/s', String total = '0 B', List<double> samples = const []}) => Container(
    padding: const EdgeInsets.fromLTRB(9, 8, 9, 5),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      border: Border.all(
        color: Theme.of(context).colorScheme.outlineVariant.withOpacity(
          Theme.of(context).brightness == Brightness.dark ? .70 : .88,
        ),
        width: 1,
      ),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(fontSize: 20, height: 1.05, fontWeight: FontWeight.bold)),
      Text('Total $total', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      const SizedBox(height: 4),
      SizedBox(height: 22, width: double.infinity,
        child: CustomPaint(painter: TrafficSparklinePainter(
          color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB),
          samples: List<double>.of(samples),
        ))),
    ]),
  );
  Future<void> _setClashMode(String mode) async {
    if (!connected) {
      showPlusVpnMessage(tr('Connect the VPN before changing routing mode', 'برای تغییر حالت مسیریابی ابتدا VPN را وصل کنید'));
      return;
    }
    try {
      await SingBox.instance.setClashMode(mode);
      _recordLog('INFO', 'Routing mode changed to $mode');
    } catch (error) {
      _recordLog('ERROR', 'Could not change routing mode: $error');
      if (mounted) showPlusVpnMessage(tr('Could not change routing mode: $error', 'تغییر حالت مسیریابی ممکن نشد: $error'));
    }
  }

  Widget mode(String text, IconData icon, bool active, VoidCallback onTap) =>
    Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF526DDB) : const Color(0xFFF0F1FC),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(children: [
          Icon(icon, color: active ? Colors.white : Colors.indigo),
          Text(text, style: TextStyle(color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w600)),
        ]),
      ),
    ));

  String _formatSessionDuration(Duration? duration) {
    if (duration == null) return '—';
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }
  Widget count(String n, String label) => Column(children: [Text(n, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)), Text(label)]);
  Widget nav(IconData icon, String label, int index) {
    final active = _activeTab == index;
    const accent = Color(0xFF526DDB);
    const indicator = Color(0xFFE9ECFF);
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() => _activeTab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: BoxDecoration(
              color: active ? indicator : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: Tween<double>(begin: .88, end: 1).animate(animation), child: child),
                ),
                child: Icon(icon, key: ValueKey(active), size: 19,
                  color: active ? accent : Colors.blueGrey),
              ),
              const SizedBox(height: 2),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: active ? accent : Colors.blueGrey,
                  fontSize: 9.5, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
            ]),
          ),
        ),
      ),
    );
  }
}

class PlusVpnMark extends StatelessWidget {
  const PlusVpnMark({super.key, this.size = 64});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size, height: size,
    child: CustomPaint(painter: _PlusVpnMarkPainter()),
  );
}

class _PlusVpnMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final bounds = Offset.zero & Size(side, side);
    final background = Paint()..color = const Color(0xFFED1844);
    canvas.drawRect(bounds, background);

    final thickness = side * .146;
    final arm = side * .467;
    final left = (side - arm) / 2;
    final top = (side - arm) / 2;
    final shadow = Paint()
      ..color = Colors.black.withOpacity(.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);
    final white = Paint()..color = Colors.white;
    final cross = Path()
      ..addRect(Rect.fromLTWH(left, top + (arm - thickness) / 2, arm, thickness))
      ..addRect(Rect.fromLTWH(left + (arm - thickness) / 2, top, thickness, arm));
    canvas.save();
    canvas.translate(side * .018, side * .022);
    canvas.drawPath(cross, shadow);
    canvas.restore();
    canvas.drawPath(cross, white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class CountryFlag extends StatelessWidget {
  const CountryFlag({super.key, required this.emoji, this.width = 48, this.height = 30});

  final String emoji;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: const Color(0xFFFFF8FA),
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: const Color(0x1F26324A)),
      boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 3, offset: Offset(0, 1))],
    ),
    clipBehavior: Clip.antiAlias,
    child: emoji == '🌐'
        ? const CustomPaint(painter: _PixelWorldMapPainter(), size: Size.infinite)
        : Text(emoji, style: TextStyle(fontSize: height * .78, height: 1), textAlign: TextAlign.center),
  );
}

class _PixelWorldMapPainter extends CustomPainter {
  const _PixelWorldMapPainter();

  static const _map = <String>[
    '.....####........###..',
    '....######.......####.',
    '..#########......####.',
    '.##########...########',
    '.#########....########',
    '..######......#######.',
    '....####.......#####..',
    '.....###.......####...',
    '......##........##....',
    '.......#..............',
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rows = _map.length;
    final columns = _map.first.length;
    final cell = (size.width / columns).clamp(1.0, size.height / rows).toDouble();
    final pixel = cell * .78;
    final mapWidth = columns * cell;
    final mapHeight = rows * cell;
    final left = (size.width - mapWidth) / 2;
    final top = (size.height - mapHeight) / 2;
    final paint = Paint()..color = const Color(0xFF1684D8);
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        if (_map[y][x] == '#') {
          canvas.drawRect(
            Rect.fromLTWH(left + x * cell + (cell - pixel) / 2,
                top + y * cell + (cell - pixel) / 2, pixel, pixel),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelWorldMapPainter oldDelegate) => false;
}


class TrafficSparklinePainter extends CustomPainter {
  TrafficSparklinePainter({required this.color, required this.samples});
  final Color color;
  final List<double> samples;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color.withOpacity(.7)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path();
    if (samples.length < 2 || samples.every((value) => value <= 0)) {
      final baseline = size.height - 5;
      path.moveTo(0, baseline);
      path.lineTo(size.width, baseline);
    } else {
      var maximum = 0.0;
      for (final value in samples) {
        if (value > maximum) maximum = value;
      }
      final span = (size.height - 8).clamp(1.0, size.height).toDouble();
      for (var i = 0; i < samples.length; i++) {
        final x = samples.length == 1 ? 0.0 : size.width * i / (samples.length - 1);
        final y = size.height - 4 - (samples[i] / maximum) * span;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant TrafficSparklinePainter oldDelegate) {
    if (oldDelegate.color != color || oldDelegate.samples.length != samples.length) return true;
    for (var i = 0; i < samples.length; i++) {
      if (oldDelegate.samples[i] != samples[i]) return true;
    }
    return false;
  }
}
