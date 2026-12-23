import 'dart:convert';
import 'dart:io';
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

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SingBox.instance.initialize(const SingBoxOptions(
    android: SingBoxAndroidOptions(notificationTitle: 'PlusVPN', stopActionTitle: 'Disconnect'),
  ));
  runApp(const PlusVpnApp());
}

class PlusVpnApp extends StatelessWidget {
  const PlusVpnApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'PlusVPN', debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF526DDB)), scaffoldBackgroundColor: const Color(0xFFF3F5FF)),
    supportedLocales: const [Locale('en'), Locale('fa')],
    localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
    home: const DashboardScreen(),
  );
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  StreamSubscription<SingBoxConnectionStatus>? _tunnelSubscription;
  StreamSubscription<List<SingBoxOutboundGroup>>? _groupsSubscription;
  StreamSubscription<SingBoxConnectionStats>? _statsSubscription;
  List<SingBoxOutboundGroup> _liveGroups = [];
  SingBoxConnectionStats? _liveStats;
  bool connected = false, persian = false, _tunnelRequestInProgress = false, hasProfile = false;
  bool _tunnelStateKnown = false;
  int _activeTab = 0;
  final List<Map<String, String>> _runtimeLogs = [];
  static const FlutterSecureStorage _secureStore = FlutterSecureStorage();
  static const String _profileSecretKey = 'plusvpn.profile.content.v1';
  static const String _profilesSecretKey = 'plusvpn.profiles.bundle.v1';
  final List<Map<String, String>> _savedProfiles = [];
  static const String _profileMetaKey = 'plusvpn.profile.metadata.v1';
  static const String _languageKey = 'plusvpn.language.persian';

  Future<void> _restoreLocalData() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final savedLanguage = preferences.getBool(_languageKey);
      final metadataText = preferences.getString(_profileMetaKey);
      final bundleText = await _secureStore.read(key: _profilesSecretKey);
      final legacyContent = await _secureStore.read(key: _profileSecretKey);
      final metadata = metadataText == null ? null : jsonDecode(metadataText);
      if (bundleText != null) {
        final decoded = jsonDecode(bundleText);
        if (decoded is List) for (final item in decoded) {
          if (item is Map && item['name'] is String && item['format'] is String && item['content'] is String) {
            _savedProfiles.add({'name': item['name'], 'format': item['format'], 'content': item['content']});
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

  Future<void> _persistProfile() async {
    try {
      if (hasProfile && _profileContent != null) {
        final i = _savedProfiles.indexWhere((p) => p['content'] == _profileContent);
        // Match by exact profile content first. A name-only OR match can overwrite
        // a different saved profile when users keep multiple profiles with the same name.
        final matchingName = i < 0 ? _savedProfiles.indexWhere((p) => p['name'] == selectedProfile && p['format'] == _profileFormat) : -1;
        final targetIndex = i >= 0 ? i : matchingName;
        final record = {'name': selectedProfile, 'format': _profileFormat, 'content': _profileContent!};
        if (targetIndex >= 0) _savedProfiles[targetIndex] = record; else _savedProfiles.add(record);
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
                    const Divider(),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6), child: Text(tr('Saved profiles', 'پروفایل‌های ذخیره‌شده'), style: const TextStyle(color: Colors.blueGrey, fontWeight: FontWeight.w700))),
                    for (final p in _savedProfiles)
                      ListTile(leading: Icon(p['content'] == _profileContent ? Icons.radio_button_checked : Icons.insert_drive_file_outlined), title: Text(p['name'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis), trailing: p['content'] == _profileContent ? Text(tr('Active', 'فعال')) : null, onTap: () { Navigator.pop(sheetContext); if (p['content'] != _profileContent) _switchSavedProfile(p); }),
                  ],
                ] : [
                  ListTile(leading: const Icon(Icons.view_list), title: Text(tr('Open proxy list', 'مشاهده فهرست پروکسی‌ها')), subtitle: Text(tr('${_configurations.length} imported endpoints', '${_configurations.length} اتصال واردشده')), onTap: () { Navigator.pop(sheetContext); setState(() => _activeTab = 1); }),
                  if (_liveGroups.isNotEmpty) ...[
                    const Divider(),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6), child: Text(tr('Live proxy groups', 'گروه‌های زنده پروکسی'), style: const TextStyle(color: Colors.blueGrey, fontWeight: FontWeight.w700))),
                    for (final group in _liveGroups)
                      ListTile(leading: const Icon(Icons.hub_outlined), title: Text(group.tag), subtitle: Text('${group.type} · ${group.selected}'), onTap: () { Navigator.pop(sheetContext); setState(() => _activeTab = 1); }),
                  ],
                  if (_configurations.isNotEmpty) ...[
                    const Divider(),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6), child: Text(tr('Imported endpoints', 'اتصال‌های واردشده'), style: const TextStyle(color: Colors.blueGrey, fontWeight: FontWeight.w700))),
                    for (var index = 0; index < _configurations.length; index++)
                      ListTile(leading: CountryFlag(emoji: _flagEmoji(_configurations[index]['country']), width: 36, height: 24), title: Text(_configurations[index]['name'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis), trailing: index == _selectedConfigurationIndex ? const Icon(Icons.check_circle, color: Color(0xFF16A765)) : null, onTap: () { setState(() => _selectedConfigurationIndex = index); Navigator.pop(sheetContext); }),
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
    _restoreLocalData();
    // The app entry point initializes sing-box before runApp. Keeping this guard
    // also lets widget tests and preview hosts render the UI without native VPN channels.
    if (SingBox.instance.isInitialized) {
      _statsSubscription = SingBox.instance.watchConnectionStats().listen((stats) {
        if (mounted) setState(() => _liveStats = stats);
      }, onError: (Object error) => _recordLog('WARNING', 'Live traffic stats unavailable: $error'));
      _groupsSubscription = SingBox.instance.watchGroups().listen((groups) {
        if (mounted) setState(() => _liveGroups = groups);
      }, onError: (Object error) => _recordLog('WARNING', 'Could not read live proxy groups: $error'));
      _tunnelSubscription = SingBox.instance.watchConnectionStatus().listen(
        (status) {
          if (!mounted) return;
          final next = status == SingBoxConnectionStatus.connected;
          final changed = connected != next;
          setState(() { connected = next; _tunnelStateKnown = true; });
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
        await SingBox.instance.connectToServers(servers);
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
  int _selectedConfigurationIndex = 0;
  String _proxySearch = '';
  String _mozillaCountry = 'DE';

  String? get _selectedCountryCode {
    if (_configurations.isEmpty || _selectedConfigurationIndex < 0 ||
        _selectedConfigurationIndex >= _configurations.length) return null;
    return _configurations[_selectedConfigurationIndex]['country'];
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
      if (rawGroups is! List) return [];
      return rawGroups.whereType<Map>().map((group) => {
        'name': (group['name'] ?? 'Proxy Group').toString(),
        'type': (group['type'] ?? 'select').toString(),
        'members': group['proxies'] is List ? (group['proxies'] as List).map((e) => e.toString()).join(', ') : '',
      }).toList();
    } catch (_) { return []; }
  }

  List<Map<String, String>> _extractConfigurations(dynamic decoded) {
    dynamic rawList;
    if (decoded is Map) rawList = decoded['proxies'] ?? decoded['outbounds'];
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
      final name = (read(['name', 'tag', 'remarks']) ?? 'Config ${i + 1}').toString();
      final metadataCountry = _countryCodeFrom(read(['country_code', 'country', 'countrycode', 'region']));
      final country = metadataCountry ?? _countryFromConfigName(name);
      final host = read(['server', 'address', 'host', 'ip']);
      final port = read(['port']);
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
    final shareLinks = _decodedShareLinkSubscription(content);
    if (shareLinks != null) {
      final lines = shareLinks.split(RegExp(r'[\r\n]+'))
          .where((line) => line.trim().isNotEmpty);
      _configurations = lines.map((line) {
        final uri = Uri.tryParse(line.trim());
        final name = uri == null
            ? 'Proxy server'
            : (uri.fragment.isNotEmpty
                ? Uri.decodeComponent(uri.fragment)
                : '${uri.scheme.toUpperCase()} ${uri.host}'.trim());
        return {
          'name': name.isEmpty ? 'Proxy server' : name,
          if (uri != null && uri.host.isNotEmpty) 'host': uri.host,
          if (uri != null && uri.hasPort) 'port': uri.port.toString(),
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

  bool _isSupportedShareLink(String line) {
    return RegExp(
      r'^(vless|vmess|trojan|ss|hysteria2|hy2|tuic|wireguard|wg|socks4|socks5h|socks5|socks|https?)://',
      caseSensitive: false,
    ).hasMatch(line.trim());
  }

  String? _decodedShareLinkSubscription(String content) {
    bool isLinkList(String value) {
      final lines = value.split(RegExp(r'[\r\n]+'))
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty &&
              !line.startsWith('#') &&
              !line.toLowerCase().startsWith('subscription-userinfo:'))
          .toList();
      return lines.isNotEmpty && lines.every(_isSupportedShareLink);
    }

    final trimmed = content.trim();
    if (isLinkList(trimmed)) return trimmed;

    String? decodeBase64(String value) {
      try {
        final compact = value.replaceAll(RegExp(r'\s+'), '');
        final normalized = compact.replaceAll('-', '+').replaceAll('_', '/');
        final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
        return utf8.decode(base64.decode(padded), allowMalformed: false).trim();
      } catch (_) {
        return null;
      }
    }

    final decoded = decodeBase64(trimmed);
    if (decoded != null && isLinkList(decoded)) return decoded;

    // Some providers encode each subscription line separately.
    final decodedLines = <String>[];
    for (final line in trimmed.split(RegExp(r'[\r\n]+'))) {
      final item = line.trim();
      if (item.isEmpty || item.startsWith('#') ||
          item.toLowerCase().startsWith('subscription-userinfo:')) continue;
      if (_isSupportedShareLink(item)) {
        decodedLines.add(item);
      } else {
        final decodedLine = decodeBase64(item);
        if (decodedLine == null || !_isSupportedShareLink(decodedLine)) return null;
        decodedLines.add(decodedLine);
      }
    }
    return decodedLines.isEmpty ? null : decodedLines.join('\n');
  }

  bool _validateProfile(String content, String format) {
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
    if (format == 'links' || _decodedShareLinkSubscription(content) != null) {
      return _decodedShareLinkSubscription(content) != null;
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
    setState(() {
      _profileContent = edited;
      _refreshConfigurations(edited, _profileFormat);
    });
    await _persistProfile();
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
    final link = _subscriptionLink();
    if (link == null) {
      showPlusVpnMessage(tr(
        'No subscription URL was found in this profile',
        'آدرس اشتراکی در این پروفایل پیدا نشد',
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
        : _profileFormat == 'conf' ? 'conf' : _profileFormat == 'links' ? 'txt' : 'yaml';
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

  Future<void> _testConfigurationTcpPing(int index) async {
    if (index < 0 || index >= _configurations.length) return;
    final config = _configurations[index];
    final host = config['host'];
    final port = int.tryParse(config['port'] ?? '');
    if (host == null || port == null || port < 1 || port > 65535) {
      showPlusVpnMessage(tr('No server/port found in this config for a TCP endpoint test', 'آدرس سرور یا پورت معتبر در این کانفیگ برای تست TCP پیدا نشد'));
      return;
    }
    if (mounted) setState(() => config['ping'] = tr('Testing…', 'در حال تست…'));
    final stopwatch = Stopwatch()..start();
    try {
      final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 4));
      stopwatch.stop();
      socket.destroy();
      if (!mounted) return;
      setState(() => config['ping'] = '${stopwatch.elapsedMilliseconds} ms');
      showPlusVpnMessage(tr('TCP endpoint responded in ${stopwatch.elapsedMilliseconds} ms', 'پاسخ TCP مقصد در ${stopwatch.elapsedMilliseconds} میلی‌ثانیه دریافت شد'));
    } on SocketException catch (_) {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Failed', 'ناموفق'));
      showPlusVpnMessage(tr('TCP connection failed for this endpoint', 'اتصال TCP به این مقصد ناموفق بود'));
    } on TimeoutException {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Timeout', 'پایان مهلت'));
      showPlusVpnMessage(tr('TCP test timed out after 4 seconds', 'تست TCP پس از ۴ ثانیه به پایان مهلت رسید'));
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
        showPlusVpnMessage(tr('Real delay for this config requires an active native tunnel', 'تأخیر واقعی این کانفیگ به تونل بومی فعال نیاز دارد'));
        return;
      case 3:
        showPlusVpnMessage(tr('Per-config editing needs a config-specific parser/editor', 'ویرایش مستقل کانفیگ به ویرایشگر اختصاصی نیاز دارد'));
        return;
      case 0:
      case 1:
      case 2:
      case 5:
      case 6:
        showPlusVpnMessage(tr('This action needs individual config share/export/group support', 'این عملیات به پشتیبانی مستقل اشتراک‌گذاری، خروجی یا گروه‌بندی نیاز دارد'));
        return;
    }
  }

  void _handleProfileAction(int action) {
    switch (action) {
      case 2:
        _copySubscriptionLink();
        return;
      case 6:
        _exportProfile();
        return;
      case 7:
        if (_configurations.isEmpty) {
          showPlusVpnMessage(tr('No server endpoint is available to test', 'مقصد سروری برای آزمایش وجود ندارد'));
        } else {
          _testConfigurationTcpPing(_selectedConfigurationIndex);
        }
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
      default:
        final labelsFa = [
          'اشتراک‌گذاری', 'اشتراک‌گذاری از طریق QR', 'کپی لینک اشتراک',
          'ویرایش', 'تغییر نام', 'انتقال به گروه', 'خروجی به عنوان فایل',
          'پینگ TCP', 'تأخیر واقعی', 'حذف',
        ];
        final labelsEn = [
          'Share', 'Share via QR', 'Copy subscription link', 'Edit',
          'Rename', 'Move to group', 'Export as file', 'TCP ping',
          'Real delay', 'Delete',
        ];
        // Remaining actions need subscription metadata, a profile parser,
        // export/share support or a running proxy engine.
        showPlusVpnMessage(persian ? labelsFa[action] : labelsEn[action]);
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
      _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to group'),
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
    setState(() {
      selectedProfile = name;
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
          Text(tr('Supports direct YAML, JSON or WireGuard .conf text URLs. Proxy-link subscriptions such as VLESS/VMess need a compatible proxy engine.', 'لینک مستقیم متن YAML، JSON یا WireGuard conf پشتیبانی می‌شود. اشتراک‌های لینک پروکسی مثل VLESS/VMess به موتور سازگار نیاز دارند.'),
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
      var format = uri.path.toLowerCase().endsWith('.json') ? 'json'
          : uri.path.toLowerCase().endsWith('.conf') ? 'conf' : 'yaml';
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
      if (_decodedShareLinkSubscription(content) != null) {
        format = 'links';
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
    final format = extension == 'json' ? 'json' : extension == 'conf' ? 'conf' : extension == 'txt' ? 'links' : 'yaml';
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
    final format = content.startsWith('[Interface]') ? 'conf' : _decodedShareLinkSubscription(content) != null ? 'links' : content.trimLeft().startsWith('{') ? 'json' : 'yaml';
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
    final format = text.startsWith('[Interface]') ? 'conf' : _decodedShareLinkSubscription(text) != null ? 'links' : text.startsWith('{') ? 'json' : 'yaml';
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
          ListTile(leading: const Icon(Icons.folder_open, color: Color(0xFF526DDB)), title: Text(tr('Choose file from device', 'انتخاب فایل از گوشی')), subtitle: Text(tr('YAML, JSON or WireGuard .conf', 'فایل YAML، JSON یا WireGuard conf')), onTap: () { Navigator.pop(ctx); importProfile(); }),
          ListTile(leading: const Icon(Icons.content_paste, color: Color(0xFF526DDB)), title: Text(tr('Import from clipboard', 'وارد کردن از کلیپ‌بورد')), subtitle: Text(tr('Copy a profile text, then import it', 'متن پروفایل را کپی و وارد کنید')), onTap: () { Navigator.pop(ctx); _importFromClipboard(); }),
          ListTile(leading: const Icon(Icons.link, color: Color(0xFF526DDB)), title: Text(tr('Import from URL', 'وارد کردن از لینک')), subtitle: Text(tr('Download profile or subscription file', 'دریافت فایل پروفایل یا اشتراک')), onTap: () { Navigator.pop(ctx); _importProfileFromUrl(); }),
          ListTile(leading: const Icon(Icons.edit_note, color: Color(0xFF526DDB)), title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')), subtitle: Text(tr('Paste YAML, JSON or WireGuard config manually', 'چسباندن دستی محتوای YAML، JSON یا WireGuard')), onTap: () { Navigator.pop(ctx); _pasteProfileContent(); }),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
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
        Positioned(left: 105, top: 105, child: Opacity(
          opacity: .43,
          child: CountryFlag(emoji: _flagEmoji(_selectedCountryCode), width: 190, height: 72),
        )),
        Positioned(left: 30, top: 112, child: IgnorePointer(child: AnimatedOpacity(
          opacity: connected ? 1 : 0,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut,
          child: const PlusVpnMark(size: 70),
        ))),
        Positioned(left: 30, top: 195, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Run time','زمان اجرا')), const Text('—', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
        ])),
        Positioned(right: 20, top: 64, child: Column(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeInOut,
            width: (MediaQuery.sizeOf(context).width * .16).clamp(56.0, 62.0).toDouble(),
            height: (MediaQuery.sizeOf(context).width * .16).clamp(56.0, 62.0).toDouble(),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF1677F2),
              boxShadow: [BoxShadow(
                color: (connected ? const Color(0xFF16A765) : const Color(0xFF526DDB)).withOpacity(connected ? .34 : .18),
                blurRadius: connected ? 28 : 12,
                spreadRadius: connected ? 12 : 7,
              )],
            ),
            child: Material(color: Colors.transparent, child: InkWell(
              customBorder: const CircleBorder(),
              onTap: (_tunnelRequestInProgress || !_tunnelStateKnown) ? null : _toggleTunnel,
              child: Icon(
                _tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new,
                color: Colors.white,
                size: (MediaQuery.sizeOf(context).width * .055).clamp(19.0, 21.0).toDouble(),
              ),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'), value: _formatTrafficRate(_liveStats?.uploadSpeed ?? 0), total: _formatTrafficTotal(_liveStats?.uploadTotal ?? 0))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true, value: _formatTrafficRate(_liveStats?.downloadSpeed ?? 0), total: _formatTrafficTotal(_liveStats?.downloadTotal ?? 0)))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _showDashboardQuickSheet(profiles: true),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
          )),
          IconButton(tooltip: tr('Quick profile access', 'دسترسی سریع پروفایل‌ها'), onPressed: () => _showDashboardQuickSheet(profiles: true), icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFF526DDB))),
          profileMenu(),
        ]),
        Text(tr('Selected profile file','فایل پروفایل انتخاب‌شده')),
        TextButton.icon(onPressed: importProfile, icon: const Icon(Icons.file_open), label: Text(tr('Import profile','وارد کردن پروفایل'))),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [count('1', tr('Groups','گروه‌ها')), count(_configurations.length.toString(), tr('Proxies','پروکسی‌ها')), count('8', tr('Rules','قوانین'))]),
      ])),
      if (_configurations.isNotEmpty) ...[
        const SizedBox(height: 16),
        panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.dns_outlined, tr('Proxies', 'پروکسی‌ها'))),
            IconButton(tooltip: tr('Quick proxy access', 'دسترسی سریع پروکسی‌ها'), onPressed: () => _showDashboardQuickSheet(profiles: false), icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFF526DDB))),
            Text('${_configurations.length} ${tr('available', 'موجود')}',
              style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F5FF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(children: [
              CountryFlag(emoji: _flagEmoji(_configurations[_selectedConfigurationIndex]['country']), width: 46, height: 30),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_configurations[_selectedConfigurationIndex]['name']!,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                Text(tr('Selected proxy', 'پروکسی انتخاب‌شده'),
                  style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
              ])),
              pill('— ms'),
              const SizedBox(width: 6),
              const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 20),
            ]),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            if (i != _selectedConfigurationIndex)
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFF),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(children: [
                    CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 38, height: 25),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text('— ms', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                    const SizedBox(width: 8),
                    const Icon(Icons.radio_button_unchecked, color: Colors.blueGrey, size: 19),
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
        _emptyState(Icons.hub_outlined, tr('VPN Hub', 'مرکز سرویس‌ها'), tr('WARP and Mozilla VPN services will appear here', 'سرویس‌های WARP و Mozilla VPN اینجا اضافه می‌شوند')),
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

  Widget _sectionHeader(IconData icon, String title, String subtitle) =>
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 44, height: 44,
        decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(14)),
        child: Icon(icon, color: const Color(0xFF526DDB))),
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

  void _showMozillaTestInfo() {
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr('Mozilla VPN location test', 'تست مکان موزیلا VPN')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Text(_flagEmoji(_mozillaCountry), style: const TextStyle(fontSize: 28)), const SizedBox(width: 10), Expanded(child: Text(_mozillaCountry, style: const TextStyle(fontWeight: FontWeight.w800)))]),
        const SizedBox(height: 12),
        Text(tr('Bridge’s reference workflow measures location latency from an active Firefox VPN tunnel. Mozilla sign-in, server discovery and native core are not yet integrated in PlusVPN, so no fabricated ping is displayed.', 'در روند Bridge، تأخیر مکان از داخل تونل فعال Firefox VPN سنجیده می‌شود. ورود موزیلا، دریافت سرورها و هسته بومی هنوز در PlusVPN متصل نیست؛ بنابراین عدد پینگ ساختگی نمایش داده نمی‌شود.')),
        const SizedBox(height: 12),
        Text(tr('Current state: preview only', 'وضعیت فعلی: پیش‌نمایش رابط'), style: const TextStyle(color: Color(0xFFED1844), fontWeight: FontWeight.w700)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
    ));
  }

  Future<void> _showMozillaLocations() async {
    const locations = <Map<String, String>>[
      {'code':'DE','name':'Germany','fa':'آلمان','city':'Frankfurt'},
      {'code':'US','name':'United States','fa':'ایالات متحده','city':'New York'},
      {'code':'GB','name':'United Kingdom','fa':'بریتانیا','city':'London'},
      {'code':'FR','name':'France','fa':'فرانسه','city':'Paris'},
      {'code':'NL','name':'Netherlands','fa':'هلند','city':'Amsterdam'},
      {'code':'CA','name':'Canada','fa':'کانادا','city':'Toronto'},
      {'code':'CH','name':'Switzerland','fa':'سوئیس','city':'Zurich'},
      {'code':'SE','name':'Sweden','fa':'سوئد','city':'Stockholm'},
      {'code':'ES','name':'Spain','fa':'اسپانیا','city':'Madrid'},
      {'code':'IT','name':'Italy','fa':'ایتالیا','city':'Milan'},
      {'code':'JP','name':'Japan','fa':'ژاپن','city':'Tokyo'},
      {'code':'SG','name':'Singapore','fa':'سنگاپور','city':'Singapore'},
    ];
    final chosen = await showModalBottomSheet<String>(context: context, isScrollControlled: true,
      backgroundColor: const Color(0xFFFFF9F7), builder: (ctx) => SafeArea(child: SizedBox(height: MediaQuery.of(ctx).size.height * .72,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(18), child: Row(children: [
            Expanded(child: Text(tr('Mozilla VPN locations', 'مکان‌های موزیلا VPN'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            Text(tr('Account required', 'نیازمند حساب'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          ])),
          const Divider(height: 1),
          Expanded(child: ListView.builder(itemCount: locations.length, itemBuilder: (ctx, i) {
            final item = locations[i];
            final code = item['code']!;
            return ListTile(leading: Text(_flagEmoji(code), style: const TextStyle(fontSize: 28)),
              title: Text(tr(item['name']!, item['fa']!)), subtitle: Text(item['city']!),
              trailing: code == _mozillaCountry ? const Icon(Icons.check_circle, color: Color(0xFFED1844)) : const Icon(Icons.chevron_right),
              onTap: () => Navigator.pop(ctx, code));
          })),
          Padding(padding: const EdgeInsets.all(14), child: Text(tr('Location list is a UI preview; actual server locations and ping require a signed-in Mozilla account and engine access.', 'این فهرست پیش‌نمایش رابط است؛ مکان‌های واقعی سرور و پینگ به ورود حساب موزیلا و دسترسی موتور نیاز دارند.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey))),
        ]))));
    if (chosen != null && mounted) setState(() => _mozillaCountry = chosen);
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
          Text(tr('Mozilla VPN / Firefox VPN', 'موزیلا VPN / فایرفاکس VPN'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          Text(tr('Account-based locations and endpoint details', 'مکان‌های وابسته به حساب و جزئیات اتصال'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
        Text(_flagEmoji(_mozillaCountry), style: const TextStyle(fontSize: 27)),
      ]),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton.icon(onPressed: _showMozillaLocations, icon: const Icon(Icons.flag_outlined), label: Text(tr('Locations & details', 'کشورها و جزئیات')))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(onPressed: () => _showMozillaTestInfo(), icon: const Icon(Icons.network_ping), label: Text(tr('Test locations', 'تست مکان‌ها')))),
      ]),
      const SizedBox(height: 8),
      Text(tr('Inspired by Bridge: account, location, quota and ping testing. Real availability requires Mozilla authentication and native integration.', 'با الهام از Bridge: حساب، مکان، سهمیه و تست پینگ. دسترسی واقعی به احراز هویت موزیلا و یکپارچه‌سازی Native نیاز دارد.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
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
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2, crossAxisSpacing: 10, mainAxisSpacing: 10,
              childAspectRatio: 1.48,
            ),
            itemBuilder: (context, tile) {
              final i = visible[tile];
              final selected = i == _selectedConfigurationIndex;
              return InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFFF9E8EB) : const Color(0xFFF5E9EA),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: selected ? const Color(0xFFED1844) : const Color(0xFFEFE1E4)),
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
                          _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
                          _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
                          _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to group'),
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
      Expanded(child: Text(tr('Selecting an item changes the dashboard flag. Tunnel routing is not connected to this selector yet.',
        'انتخاب هر مورد پرچم داشبورد را تغییر می‌دهد؛ انتخاب مسیر هنوز به موتور تونل متصل نیست.'),
        style: const TextStyle(fontSize: 12, color: Colors.blueGrey))),
    ])),
  ]);

  Widget _profilesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [Expanded(child: Text('${_savedProfiles.length} ${tr('saved profiles', 'پروفایل ذخیره‌شده')}', style: const TextStyle(color: Colors.blueGrey))), TextButton.icon(onPressed: _showSavedProfiles, icon: const Icon(Icons.swap_horiz), label: Text(tr('Switch profile', 'تغییر پروفایل')))]),
    const SizedBox(height: 8),
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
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
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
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
                  decoration: const InputDecoration(hintText: 'tls://1.1.1.1\nhttps://dns.google/dns-query', border: OutlineInputBorder())),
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
                final servers = dnsController.text.split(';').map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
                try {
                  await SingBox.instance.saveRoutingRules(rules.copyWith(dnsServers: servers, mode: mode, bypassLan: bypassLan, blockAds: blockAds));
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
      _toolTile(Icons.swap_vert, tr('Requests', 'درخواست‌ها'), tr('Inspect connection requests when engine support is available', 'مشاهده درخواست‌های اتصال با پشتیبانی موتور شبکه'), () => _showToolDetails('Requests', 'درخواست‌ها', 'Connection request history and per-request details require the native proxy core.', 'تاریخچه درخواست‌ها و جزئیات هر درخواست به هسته بومی پروکسی نیاز دارد.')),
      _toolTile(Icons.memory, tr('Resources', 'منابع'), tr('Manage routing and geo databases', 'مدیریت منابع مسیریابی و پایگاه‌های Geo'), () => _showToolDetails('Resources', 'منابع', 'GeoIP, GeoSite and rule resources are managed by the proxy engine. PlusVPN will expose update status and manual refresh after engine integration.', 'منابع GeoIP، GeoSite و قوانین توسط موتور پروکسی مدیریت می‌شوند. پس از اتصال موتور، وضعیت و به‌روزرسانی دستی اضافه می‌شود.')),
      _toolTile(Icons.pie_chart_outline, tr('Traffic usage', 'مصرف ترافیک'), tr('Upload, download and session totals', 'آمار ارسال، دریافت و مصرف نشست'), () => _showToolDetails('Traffic usage', 'مصرف ترافیک', 'Live counters and session history need native tunnel traffic statistics; no simulated values are shown.', 'آمار زنده و تاریخچه نشست به شمارنده‌های ترافیک تونل بومی نیاز دارد؛ مقدار شبیه‌سازی‌شده نمایش داده نمی‌شود.')),
    ]),
    _toolsGroup(tr('Core', 'هسته شبکه'), [
      _toolTile(Icons.vpn_key, tr('Network', 'شبکه'), tr('Ports, routing, TUN and network behavior', 'پورت‌ها، مسیریابی، TUN و رفتار شبکه'), () => _showToolDetails('Network', 'شبکه', 'Core network settings include mixed/http/socks ports, TUN mode, routing, IPv6 and connection behavior. Changes are UI-only until the native core is connected.', 'تنظیمات شبکه شامل پورت‌های Mixed/HTTP/SOCKS، حالت TUN، مسیریابی، IPv6 و رفتار اتصال است. تغییرات تا اتصال هسته بومی صرفاً رابط کاربری هستند.')),
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), _showDnsSettingsDialog),
      _toolTile(Icons.admin_panel_settings, tr('Access control', 'کنترل دسترسی'), tr('Choose which apps use the VPN', 'انتخاب برنامه‌های عبوری از VPN'), () => _showToolDetails('Access control', 'کنترل دسترسی', 'Android app-level include/exclude routing requires native VPN service and package selection permissions.', 'مسیریابی انتخابی برنامه‌های اندروید به سرویس VPN بومی و مجوز انتخاب بسته‌ها نیاز دارد.')),
      _toolTile(Icons.devices, tr('Tailscale', 'Tailscale'), tr('Status, devices and inbound options', 'وضعیت، دستگاه‌ها و تنظیمات ورودی'), () => _showToolDetails('Tailscale', 'Tailscale', 'Tailscale status, device list, inbound configuration and integration controls are listed for future native/core integration.', 'وضعیت Tailscale، فهرست دستگاه‌ها، تنظیمات Inbound و کنترل‌های یکپارچه‌سازی برای اتصال موتور در نظر گرفته شده‌اند.')),
    ]),
    _toolsGroup(tr('MITM', 'MITM'), [
      _toolTile(Icons.lock_outline, tr('HTTPS decryption', 'رمزگشایی HTTPS'), tr('Toggle HTTPS interception (requires trusted certificate)', 'فعال‌سازی رهگیری HTTPS (نیازمند گواهی معتبر)'), () => _showToolDetails('HTTPS decryption', 'رمزگشایی HTTPS', 'HTTPS interception is security-sensitive and must remain off until a certificate is explicitly installed and the user enables it. Native MITM support is not integrated.', 'رهگیری HTTPS حساسیت امنیتی دارد و تا نصب گواهی و فعال‌سازی صریح کاربر باید خاموش بماند. پشتیبانی MITM بومی هنوز متصل نیست.')),
      _toolTile(Icons.verified_user_outlined, tr('Certificate', 'گواهی'), tr('Install and inspect MITM certificate', 'نصب و بررسی گواهی MITM'), () => _showToolDetails('Certificate', 'گواهی', 'Certificate generation, installation and trust status require native certificate management. Android user certificates do not automatically apply to every app.', 'ساخت، نصب و وضعیت اعتماد گواهی به مدیریت بومی گواهی نیاز دارد. گواهی کاربر اندروید لزوماً برای همه برنامه‌ها معتبر نیست.')),
      _toolTile(Icons.extension_outlined, tr('Modules', 'ماژول‌ها'), tr('Manage MITM processing modules', 'مدیریت ماژول‌های پردازش MITM'), () => _showToolDetails('Modules', 'ماژول‌ها', 'MITM modules and their detailed configuration require the proxy core module interface.', 'ماژول‌های MITM و تنظیمات جزئی آن‌ها به رابط ماژول موتور پروکسی نیاز دارند.')),
      _toolTile(Icons.language, tr('Hostname', 'نام میزبان'), tr('Hostname matching and overrides', 'تطبیق و بازنویسی نام میزبان'), () => _showToolDetails('Hostname', 'نام میزبان', 'Hostname rules and overrides are engine-managed configuration.', 'قوانین و بازنویسی نام میزبان توسط موتور مدیریت می‌شوند.')),
      _toolTile(Icons.tune, tr('Options', 'گزینه‌ها'), tr('Advanced MITM behavior', 'رفتار پیشرفته MITM'), () => _showToolDetails('Options', 'گزینه‌ها', 'Advanced MITM options will be exposed with validation and safe defaults after native support is added.', 'گزینه‌های پیشرفته MITM پس از افزودن پشتیبانی بومی همراه با اعتبارسنجی و مقادیر امن ارائه می‌شوند.')),
    ]),
    _toolsGroup(tr('Settings', 'تنظیمات'), [
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
      _toolTile(Icons.palette_outlined, tr('Theme', 'پوسته'), tr('PlusVPN color theme', 'پوسته رنگی PlusVPN'), () => _showToolDetails('Theme', 'پوسته', 'PlusVPN currently uses its approved pale rose background, cream cards and red accent palette. Theme presets and persistence can be added later.', 'فعلاً رنگ‌بندی تأییدشده PlusVPN شامل پس‌زمینه صورتی روشن، کارت کرم و رنگ تأکیدی قرمز است. پوسته‌های دیگر و ذخیره‌سازی در آینده اضافه می‌شوند.')),
      _toolTile(Icons.backup_outlined, tr('Backup and restore', 'پشتیبان‌گیری و بازیابی'), tr('Export or restore app settings and profiles', 'خروجی و بازیابی تنظیمات و پروفایل‌ها'), () => _showToolDetails('Backup and restore', 'پشتیبان‌گیری و بازیابی', 'A full backup must include profiles, app preferences and groups. Current profile export is available; complete settings backup/restore is not yet implemented.', 'نسخه پشتیبان کامل باید پروفایل‌ها، تنظیمات برنامه و گروه‌ها را شامل شود. خروجی پروفایل فعلی موجود است؛ پشتیبان‌گیری و بازیابی کامل تنظیمات هنوز پیاده‌سازی نشده.')),
      _toolTile(Icons.settings_outlined, tr('General', 'عمومی'), tr('Startup, notifications and app behavior', 'شروع برنامه، اعلان‌ها و رفتار عمومی'), () => _showToolDetails('General', 'عمومی', 'General preferences planned: startup behavior, notifications, language, confirmation prompts and diagnostic logging.', 'تنظیمات عمومی شامل رفتار شروع، اعلان‌ها، زبان، تأیید عملیات و گزارش خطا در نظر گرفته شده است.')),
      _toolTile(Icons.keyboard_outlined, tr('Hotkey', 'میانبر صفحه‌کلید'), tr('Keyboard shortcut configuration', 'تنظیم میانبرهای صفحه‌کلید'), () => _showToolDetails('Hotkey', 'میانبر صفحه‌کلید', 'FlClash includes configurable desktop hotkeys. PlusVPN will show this only on supported platforms after keyboard shortcut handling is added.', 'FlClash میانبرهای قابل تنظیم دسکتاپ دارد. در PlusVPN پس از افزودن پشتیبانی میانبر، این گزینه در پلتفرم‌های سازگار فعال می‌شود.')),
      _toolTile(Icons.developer_mode, tr('Developer mode', 'حالت توسعه‌دهنده'), tr('Diagnostics and advanced developer options', 'عیب‌یابی و گزینه‌های پیشرفته توسعه'), () => _showToolDetails('Developer mode', 'حالت توسعه‌دهنده', 'Developer options should include diagnostic logs, core version, configuration validation and safe troubleshooting actions. Not enabled as a privileged mode yet.', 'گزینه‌های توسعه باید گزارش تشخیصی، نسخه هسته، اعتبارسنجی پیکربندی و ابزار عیب‌یابی امن را شامل شود. هنوز حالت دارای دسترسی ویژه فعال نشده است.')),
    ]),
    _toolsGroup(tr('Other', 'سایر'), [
      _toolTile(Icons.gavel, tr('Disclaimer', 'سلب مسئولیت'), tr('Privacy, security and usage notice', 'اطلاعیه حریم خصوصی، امنیت و استفاده'), () => _showToolDetails('Disclaimer', 'سلب مسئولیت', 'PlusVPN is a client interface in development. VPN protection depends on a working native tunnel; do not assume traffic is protected while the engine is unavailable.', 'PlusVPN در حال توسعه است. حفاظت VPN به تونل بومی فعال وابسته است؛ تا زمان در دسترس نبودن موتور، ترافیک را محافظت‌شده فرض نکنید.')),
      _toolTile(Icons.info_outline, tr('About', 'درباره'), tr('Version and project status', 'نسخه و وضعیت پروژه'), () => _showToolDetails('About PlusVPN', 'درباره PlusVPN', 'PlusVPN Flutter client prototype. Native VPN engine, production traffic counters and several advanced tools remain under development.', 'نمونه کلاینت Flutter پروژه PlusVPN. موتور بومی VPN، شمارنده‌های ترافیک واقعی و چند ابزار پیشرفته همچنان در حال توسعه‌اند.')),
    ]),
  ]);

  Widget _toolsGroup(String title, List<Widget> items) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(left: 12, bottom: 10), child: Text(title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF6B4E54)))),
      panel(Column(children: items)),
    ]),
  );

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
    decoration: BoxDecoration(color: const Color(0xFFF3F5FF), borderRadius: BorderRadius.circular(18)),
    child: Row(children: [
      Icon(icon, color: const Color(0xFF526DDB), size: 21),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
      ])),
    ]),
  );

  Widget _actionRow(IconData icon, String label, VoidCallback action, {bool destructive = false}) =>
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: destructive ? const Color(0xFFED1844) : const Color(0xFF526DDB)),
      title: Text(label, style: TextStyle(color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: FontWeight.w600)),
      trailing: const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget _toolTile(IconData icon, String title, String subtitle, VoidCallback action, {Widget? trailing}) =>
    ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      leading: Container(width: 42, height: 42,
        decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: const Color(0xFF526DDB))),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget panel(Widget child) => Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30), boxShadow: [BoxShadow(color: Colors.black.withOpacity(.05), blurRadius: 18, offset: const Offset(0,7))]), child: child);
  Widget pill(String text, {Color color = const Color(0xFFE9ECFF)}) => Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(24)), child: Text(text));
  Widget heading(IconData icon, String text) => Row(children: [Icon(icon), const SizedBox(width: 10), Text(text, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold))]);
  String _formatTrafficRate(num value) => value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(2)} MB/s' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB/s' : '${value.toStringAsFixed(0)} B/s';
  String _formatTrafficTotal(num value) => value >= 1024 * 1024 * 1024 ? '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB' : value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(1)} MB' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB' : '${value.toStringAsFixed(0)} B';
  Widget speedCard(IconData icon, String text, {bool red = false, String value = '0 B/s', String total = '0 B'}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      Text(value, style: const TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      Text('Total $total', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      const SizedBox(height: 4),
      SizedBox(height: 42, width: double.infinity,
        child: CustomPaint(painter: TrafficSparklinePainter(
          color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB),
        ))),
    ]),
  );
  Widget mode(String text, IconData icon, bool active) => Expanded(child: Container(margin: const EdgeInsets.symmetric(horizontal: 3), padding: const EdgeInsets.symmetric(vertical: 14), decoration: BoxDecoration(color: active ? const Color(0xFF526DDB) : const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)), child: Column(children: [Icon(icon, color: active ? Colors.white : Colors.indigo), Text(text, style: TextStyle(color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w600))])));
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

    final thickness = side * .19;
    final arm = side * .64;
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
    canvas.translate(side * .025, side * .035);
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
    child: Text(emoji, style: TextStyle(fontSize: height * .78, height: 1), textAlign: TextAlign.center),
  );
}


class TrafficSparklinePainter extends CustomPainter {
  TrafficSparklinePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Until native tunnel traffic counters are integrated, render a neutral
    // baseline instead of inventing fluctuating network-speed measurements.
    final baseline = size.height - 5;
    final line = Paint()
      ..color = color.withOpacity(.55)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(0, baseline)
      ..lineTo(size.width, baseline);
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant TrafficSparklinePainter oldDelegate) => oldDelegate.color != color;
}
,
        multiLine: true,
      ).hasMatch(content);
      final hasPeer = RegExp(
        r'^\s*\[Peer\]\s*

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
    setState(() {
      _profileContent = edited;
      _refreshConfigurations(edited, _profileFormat);
    });
    await _persistProfile();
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
    final link = _subscriptionLink();
    if (link == null) {
      showPlusVpnMessage(tr(
        'No subscription URL was found in this profile',
        'آدرس اشتراکی در این پروفایل پیدا نشد',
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
        : _profileFormat == 'conf' ? 'conf' : 'yaml';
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

  Future<void> _testConfigurationTcpPing(int index) async {
    if (index < 0 || index >= _configurations.length) return;
    final config = _configurations[index];
    final host = config['host'];
    final port = int.tryParse(config['port'] ?? '');
    if (host == null || port == null || port < 1 || port > 65535) {
      showPlusVpnMessage(tr('No server/port found in this config for a TCP endpoint test', 'آدرس سرور یا پورت معتبر در این کانفیگ برای تست TCP پیدا نشد'));
      return;
    }
    if (mounted) setState(() => config['ping'] = tr('Testing…', 'در حال تست…'));
    final stopwatch = Stopwatch()..start();
    try {
      final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 4));
      stopwatch.stop();
      socket.destroy();
      if (!mounted) return;
      setState(() => config['ping'] = '${stopwatch.elapsedMilliseconds} ms');
      showPlusVpnMessage(tr('TCP endpoint responded in ${stopwatch.elapsedMilliseconds} ms', 'پاسخ TCP مقصد در ${stopwatch.elapsedMilliseconds} میلی‌ثانیه دریافت شد'));
    } on SocketException catch (_) {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Failed', 'ناموفق'));
      showPlusVpnMessage(tr('TCP connection failed for this endpoint', 'اتصال TCP به این مقصد ناموفق بود'));
    } on TimeoutException {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Timeout', 'پایان مهلت'));
      showPlusVpnMessage(tr('TCP test timed out after 4 seconds', 'تست TCP پس از ۴ ثانیه به پایان مهلت رسید'));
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
        showPlusVpnMessage(tr('TCP ping for this config requires the native proxy engine', 'پینگ TCP این کانفیگ به موتور بومی پروکسی نیاز دارد'));
        return;
      case 8:
        showPlusVpnMessage(tr('Real delay for this config requires an active native tunnel', 'تأخیر واقعی این کانفیگ به تونل بومی فعال نیاز دارد'));
        return;
      case 3:
        showPlusVpnMessage(tr('Per-config editing needs a config-specific parser/editor', 'ویرایش مستقل کانفیگ به ویرایشگر اختصاصی نیاز دارد'));
        return;
      case 0:
      case 1:
      case 2:
      case 5:
      case 6:
        showPlusVpnMessage(tr('This action needs individual config share/export/group support', 'این عملیات به پشتیبانی مستقل اشتراک‌گذاری، خروجی یا گروه‌بندی نیاز دارد'));
        return;
    }
  }

  void _handleProfileAction(int action) {
    switch (action) {
      case 2:
        _copySubscriptionLink();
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
      default:
        final labelsFa = [
          'اشتراک‌گذاری', 'اشتراک‌گذاری از طریق QR', 'کپی لینک اشتراک',
          'ویرایش', 'تغییر نام', 'انتقال به گروه', 'خروجی به عنوان فایل',
          'پینگ TCP', 'تأخیر واقعی', 'حذف',
        ];
        final labelsEn = [
          'Share', 'Share via QR', 'Copy subscription link', 'Edit',
          'Rename', 'Move to group', 'Export as file', 'TCP ping',
          'Real delay', 'Delete',
        ];
        // Remaining actions need subscription metadata, a profile parser,
        // export/share support or a running proxy engine.
        showPlusVpnMessage(persian ? labelsFa[action] : labelsEn[action]);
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
      _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to group'),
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
    setState(() {
      selectedProfile = name;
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
          Text(tr('Supports direct YAML, JSON or WireGuard .conf text URLs. Proxy-link subscriptions such as VLESS/VMess need a compatible proxy engine.', 'لینک مستقیم متن YAML، JSON یا WireGuard conf پشتیبانی می‌شود. اشتراک‌های لینک پروکسی مثل VLESS/VMess به موتور سازگار نیاز دارند.'),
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
      var format = uri.path.toLowerCase().endsWith('.json') ? 'json'
          : uri.path.toLowerCase().endsWith('.conf') ? 'conf' : 'yaml';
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
      allowedExtensions: ['yaml', 'yml', 'json', 'conf'],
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
    final format = extension == 'json' ? 'json' : extension == 'conf' ? 'conf' : 'yaml';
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
    final format = content.startsWith('[Interface]') ? 'conf' : content.trimLeft().startsWith('{') ? 'json' : 'yaml';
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
    final format = text.startsWith('[Interface]') ? 'conf' : text.startsWith('{') ? 'json' : 'yaml';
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
          ListTile(leading: const Icon(Icons.folder_open, color: Color(0xFF526DDB)), title: Text(tr('Choose file from device', 'انتخاب فایل از گوشی')), subtitle: Text(tr('YAML, JSON or WireGuard .conf', 'فایل YAML، JSON یا WireGuard conf')), onTap: () { Navigator.pop(ctx); importProfile(); }),
          ListTile(leading: const Icon(Icons.content_paste, color: Color(0xFF526DDB)), title: Text(tr('Import from clipboard', 'وارد کردن از کلیپ‌بورد')), subtitle: Text(tr('Copy a profile text, then import it', 'متن پروفایل را کپی و وارد کنید')), onTap: () { Navigator.pop(ctx); _importFromClipboard(); }),
          ListTile(leading: const Icon(Icons.link, color: Color(0xFF526DDB)), title: Text(tr('Import from URL', 'وارد کردن از لینک')), subtitle: Text(tr('Download profile or subscription file', 'دریافت فایل پروفایل یا اشتراک')), onTap: () { Navigator.pop(ctx); _importProfileFromUrl(); }),
          ListTile(leading: const Icon(Icons.edit_note, color: Color(0xFF526DDB)), title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')), subtitle: Text(tr('Paste YAML, JSON or WireGuard config manually', 'چسباندن دستی محتوای YAML، JSON یا WireGuard')), onTap: () { Navigator.pop(ctx); _pasteProfileContent(); }),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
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
        Positioned(left: 105, top: 105, child: Opacity(
          opacity: .43,
          child: CountryFlag(emoji: _flagEmoji(_selectedCountryCode), width: 190, height: 72),
        )),
        Positioned(left: 30, top: 112, child: IgnorePointer(child: AnimatedOpacity(
          opacity: connected ? 1 : 0,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut,
          child: const PlusVpnMark(size: 70),
        ))),
        Positioned(left: 30, top: 195, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Run time','زمان اجرا')), const Text('—', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
        ])),
        Positioned(right: 20, top: 64, child: Column(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeInOut,
            width: (MediaQuery.sizeOf(context).width * .16).clamp(56.0, 62.0).toDouble(),
            height: (MediaQuery.sizeOf(context).width * .16).clamp(56.0, 62.0).toDouble(),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF1677F2),
              boxShadow: [BoxShadow(
                color: (connected ? const Color(0xFF16A765) : const Color(0xFF526DDB)).withOpacity(connected ? .34 : .18),
                blurRadius: connected ? 28 : 12,
                spreadRadius: connected ? 12 : 7,
              )],
            ),
            child: Material(color: Colors.transparent, child: InkWell(
              customBorder: const CircleBorder(),
              onTap: (_tunnelRequestInProgress || !_tunnelStateKnown) ? null : _toggleTunnel,
              child: Icon(
                _tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new,
                color: Colors.white,
                size: (MediaQuery.sizeOf(context).width * .055).clamp(19.0, 21.0).toDouble(),
              ),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'), value: _formatTrafficRate(_liveStats?.uploadSpeed ?? 0), total: _formatTrafficTotal(_liveStats?.uploadTotal ?? 0))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true, value: _formatTrafficRate(_liveStats?.downloadSpeed ?? 0), total: _formatTrafficTotal(_liveStats?.downloadTotal ?? 0)))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _showDashboardQuickSheet(profiles: true),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
          )),
          IconButton(tooltip: tr('Quick profile access', 'دسترسی سریع پروفایل‌ها'), onPressed: () => _showDashboardQuickSheet(profiles: true), icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFF526DDB))),
          profileMenu(),
        ]),
        Text(tr('Selected profile file','فایل پروفایل انتخاب‌شده')),
        TextButton.icon(onPressed: importProfile, icon: const Icon(Icons.file_open), label: Text(tr('Import profile','وارد کردن پروفایل'))),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [count('1', tr('Groups','گروه‌ها')), count(_configurations.length.toString(), tr('Proxies','پروکسی‌ها')), count('8', tr('Rules','قوانین'))]),
      ])),
      if (_configurations.isNotEmpty) ...[
        const SizedBox(height: 16),
        panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.dns_outlined, tr('Proxies', 'پروکسی‌ها'))),
            IconButton(tooltip: tr('Quick proxy access', 'دسترسی سریع پروکسی‌ها'), onPressed: () => _showDashboardQuickSheet(profiles: false), icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFF526DDB))),
            Text('${_configurations.length} ${tr('available', 'موجود')}',
              style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F5FF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(children: [
              CountryFlag(emoji: _flagEmoji(_configurations[_selectedConfigurationIndex]['country']), width: 46, height: 30),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_configurations[_selectedConfigurationIndex]['name']!,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                Text(tr('Selected proxy', 'پروکسی انتخاب‌شده'),
                  style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
              ])),
              pill('— ms'),
              const SizedBox(width: 6),
              const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 20),
            ]),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            if (i != _selectedConfigurationIndex)
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFF),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(children: [
                    CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 38, height: 25),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text('— ms', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                    const SizedBox(width: 8),
                    const Icon(Icons.radio_button_unchecked, color: Colors.blueGrey, size: 19),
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
        _emptyState(Icons.hub_outlined, tr('VPN Hub', 'مرکز سرویس‌ها'), tr('WARP and Mozilla VPN services will appear here', 'سرویس‌های WARP و Mozilla VPN اینجا اضافه می‌شوند')),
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

  Widget _sectionHeader(IconData icon, String title, String subtitle) =>
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 44, height: 44,
        decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(14)),
        child: Icon(icon, color: const Color(0xFF526DDB))),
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

  void _showMozillaTestInfo() {
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr('Mozilla VPN location test', 'تست مکان موزیلا VPN')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Text(_flagEmoji(_mozillaCountry), style: const TextStyle(fontSize: 28)), const SizedBox(width: 10), Expanded(child: Text(_mozillaCountry, style: const TextStyle(fontWeight: FontWeight.w800)))]),
        const SizedBox(height: 12),
        Text(tr('Bridge’s reference workflow measures location latency from an active Firefox VPN tunnel. Mozilla sign-in, server discovery and native core are not yet integrated in PlusVPN, so no fabricated ping is displayed.', 'در روند Bridge، تأخیر مکان از داخل تونل فعال Firefox VPN سنجیده می‌شود. ورود موزیلا، دریافت سرورها و هسته بومی هنوز در PlusVPN متصل نیست؛ بنابراین عدد پینگ ساختگی نمایش داده نمی‌شود.')),
        const SizedBox(height: 12),
        Text(tr('Current state: preview only', 'وضعیت فعلی: پیش‌نمایش رابط'), style: const TextStyle(color: Color(0xFFED1844), fontWeight: FontWeight.w700)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
    ));
  }

  Future<void> _showMozillaLocations() async {
    const locations = <Map<String, String>>[
      {'code':'DE','name':'Germany','fa':'آلمان','city':'Frankfurt'},
      {'code':'US','name':'United States','fa':'ایالات متحده','city':'New York'},
      {'code':'GB','name':'United Kingdom','fa':'بریتانیا','city':'London'},
      {'code':'FR','name':'France','fa':'فرانسه','city':'Paris'},
      {'code':'NL','name':'Netherlands','fa':'هلند','city':'Amsterdam'},
      {'code':'CA','name':'Canada','fa':'کانادا','city':'Toronto'},
      {'code':'CH','name':'Switzerland','fa':'سوئیس','city':'Zurich'},
      {'code':'SE','name':'Sweden','fa':'سوئد','city':'Stockholm'},
      {'code':'ES','name':'Spain','fa':'اسپانیا','city':'Madrid'},
      {'code':'IT','name':'Italy','fa':'ایتالیا','city':'Milan'},
      {'code':'JP','name':'Japan','fa':'ژاپن','city':'Tokyo'},
      {'code':'SG','name':'Singapore','fa':'سنگاپور','city':'Singapore'},
    ];
    final chosen = await showModalBottomSheet<String>(context: context, isScrollControlled: true,
      backgroundColor: const Color(0xFFFFF9F7), builder: (ctx) => SafeArea(child: SizedBox(height: MediaQuery.of(ctx).size.height * .72,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(18), child: Row(children: [
            Expanded(child: Text(tr('Mozilla VPN locations', 'مکان‌های موزیلا VPN'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            Text(tr('Account required', 'نیازمند حساب'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          ])),
          const Divider(height: 1),
          Expanded(child: ListView.builder(itemCount: locations.length, itemBuilder: (ctx, i) {
            final item = locations[i];
            final code = item['code']!;
            return ListTile(leading: Text(_flagEmoji(code), style: const TextStyle(fontSize: 28)),
              title: Text(tr(item['name']!, item['fa']!)), subtitle: Text(item['city']!),
              trailing: code == _mozillaCountry ? const Icon(Icons.check_circle, color: Color(0xFFED1844)) : const Icon(Icons.chevron_right),
              onTap: () => Navigator.pop(ctx, code));
          })),
          Padding(padding: const EdgeInsets.all(14), child: Text(tr('Location list is a UI preview; actual server locations and ping require a signed-in Mozilla account and engine access.', 'این فهرست پیش‌نمایش رابط است؛ مکان‌های واقعی سرور و پینگ به ورود حساب موزیلا و دسترسی موتور نیاز دارند.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey))),
        ]))));
    if (chosen != null && mounted) setState(() => _mozillaCountry = chosen);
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
          Text(tr('Mozilla VPN / Firefox VPN', 'موزیلا VPN / فایرفاکس VPN'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          Text(tr('Account-based locations and endpoint details', 'مکان‌های وابسته به حساب و جزئیات اتصال'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
        Text(_flagEmoji(_mozillaCountry), style: const TextStyle(fontSize: 27)),
      ]),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton.icon(onPressed: _showMozillaLocations, icon: const Icon(Icons.flag_outlined), label: Text(tr('Locations & details', 'کشورها و جزئیات')))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(onPressed: () => _showMozillaTestInfo(), icon: const Icon(Icons.network_ping), label: Text(tr('Test locations', 'تست مکان‌ها')))),
      ]),
      const SizedBox(height: 8),
      Text(tr('Inspired by Bridge: account, location, quota and ping testing. Real availability requires Mozilla authentication and native integration.', 'با الهام از Bridge: حساب، مکان، سهمیه و تست پینگ. دسترسی واقعی به احراز هویت موزیلا و یکپارچه‌سازی Native نیاز دارد.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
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
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2, crossAxisSpacing: 10, mainAxisSpacing: 10,
              childAspectRatio: 1.48,
            ),
            itemBuilder: (context, tile) {
              final i = visible[tile];
              final selected = i == _selectedConfigurationIndex;
              return InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFFF9E8EB) : const Color(0xFFF5E9EA),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: selected ? const Color(0xFFED1844) : const Color(0xFFEFE1E4)),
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
                          _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
                          _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
                          _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to group'),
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
      Expanded(child: Text(tr('Selecting an item changes the dashboard flag. Tunnel routing is not connected to this selector yet.',
        'انتخاب هر مورد پرچم داشبورد را تغییر می‌دهد؛ انتخاب مسیر هنوز به موتور تونل متصل نیست.'),
        style: const TextStyle(fontSize: 12, color: Colors.blueGrey))),
    ])),
  ]);

  Widget _profilesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [Expanded(child: Text('${_savedProfiles.length} ${tr('saved profiles', 'پروفایل ذخیره‌شده')}', style: const TextStyle(color: Colors.blueGrey))), TextButton.icon(onPressed: _showSavedProfiles, icon: const Icon(Icons.swap_horiz), label: Text(tr('Switch profile', 'تغییر پروفایل')))]),
    const SizedBox(height: 8),
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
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
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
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
                  decoration: const InputDecoration(hintText: 'tls://1.1.1.1\nhttps://dns.google/dns-query', border: OutlineInputBorder())),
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
                final servers = dnsController.text.split(';').map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
                try {
                  await SingBox.instance.saveRoutingRules(rules.copyWith(dnsServers: servers, mode: mode, bypassLan: bypassLan, blockAds: blockAds));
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
      _toolTile(Icons.swap_vert, tr('Requests', 'درخواست‌ها'), tr('Inspect connection requests when engine support is available', 'مشاهده درخواست‌های اتصال با پشتیبانی موتور شبکه'), () => _showToolDetails('Requests', 'درخواست‌ها', 'Connection request history and per-request details require the native proxy core.', 'تاریخچه درخواست‌ها و جزئیات هر درخواست به هسته بومی پروکسی نیاز دارد.')),
      _toolTile(Icons.memory, tr('Resources', 'منابع'), tr('Manage routing and geo databases', 'مدیریت منابع مسیریابی و پایگاه‌های Geo'), () => _showToolDetails('Resources', 'منابع', 'GeoIP, GeoSite and rule resources are managed by the proxy engine. PlusVPN will expose update status and manual refresh after engine integration.', 'منابع GeoIP، GeoSite و قوانین توسط موتور پروکسی مدیریت می‌شوند. پس از اتصال موتور، وضعیت و به‌روزرسانی دستی اضافه می‌شود.')),
      _toolTile(Icons.pie_chart_outline, tr('Traffic usage', 'مصرف ترافیک'), tr('Upload, download and session totals', 'آمار ارسال، دریافت و مصرف نشست'), () => _showToolDetails('Traffic usage', 'مصرف ترافیک', 'Live counters and session history need native tunnel traffic statistics; no simulated values are shown.', 'آمار زنده و تاریخچه نشست به شمارنده‌های ترافیک تونل بومی نیاز دارد؛ مقدار شبیه‌سازی‌شده نمایش داده نمی‌شود.')),
    ]),
    _toolsGroup(tr('Core', 'هسته شبکه'), [
      _toolTile(Icons.vpn_key, tr('Network', 'شبکه'), tr('Ports, routing, TUN and network behavior', 'پورت‌ها، مسیریابی، TUN و رفتار شبکه'), () => _showToolDetails('Network', 'شبکه', 'Core network settings include mixed/http/socks ports, TUN mode, routing, IPv6 and connection behavior. Changes are UI-only until the native core is connected.', 'تنظیمات شبکه شامل پورت‌های Mixed/HTTP/SOCKS، حالت TUN، مسیریابی، IPv6 و رفتار اتصال است. تغییرات تا اتصال هسته بومی صرفاً رابط کاربری هستند.')),
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), _showDnsSettingsDialog),
      _toolTile(Icons.admin_panel_settings, tr('Access control', 'کنترل دسترسی'), tr('Choose which apps use the VPN', 'انتخاب برنامه‌های عبوری از VPN'), () => _showToolDetails('Access control', 'کنترل دسترسی', 'Android app-level include/exclude routing requires native VPN service and package selection permissions.', 'مسیریابی انتخابی برنامه‌های اندروید به سرویس VPN بومی و مجوز انتخاب بسته‌ها نیاز دارد.')),
      _toolTile(Icons.devices, tr('Tailscale', 'Tailscale'), tr('Status, devices and inbound options', 'وضعیت، دستگاه‌ها و تنظیمات ورودی'), () => _showToolDetails('Tailscale', 'Tailscale', 'Tailscale status, device list, inbound configuration and integration controls are listed for future native/core integration.', 'وضعیت Tailscale، فهرست دستگاه‌ها، تنظیمات Inbound و کنترل‌های یکپارچه‌سازی برای اتصال موتور در نظر گرفته شده‌اند.')),
    ]),
    _toolsGroup(tr('MITM', 'MITM'), [
      _toolTile(Icons.lock_outline, tr('HTTPS decryption', 'رمزگشایی HTTPS'), tr('Toggle HTTPS interception (requires trusted certificate)', 'فعال‌سازی رهگیری HTTPS (نیازمند گواهی معتبر)'), () => _showToolDetails('HTTPS decryption', 'رمزگشایی HTTPS', 'HTTPS interception is security-sensitive and must remain off until a certificate is explicitly installed and the user enables it. Native MITM support is not integrated.', 'رهگیری HTTPS حساسیت امنیتی دارد و تا نصب گواهی و فعال‌سازی صریح کاربر باید خاموش بماند. پشتیبانی MITM بومی هنوز متصل نیست.')),
      _toolTile(Icons.verified_user_outlined, tr('Certificate', 'گواهی'), tr('Install and inspect MITM certificate', 'نصب و بررسی گواهی MITM'), () => _showToolDetails('Certificate', 'گواهی', 'Certificate generation, installation and trust status require native certificate management. Android user certificates do not automatically apply to every app.', 'ساخت، نصب و وضعیت اعتماد گواهی به مدیریت بومی گواهی نیاز دارد. گواهی کاربر اندروید لزوماً برای همه برنامه‌ها معتبر نیست.')),
      _toolTile(Icons.extension_outlined, tr('Modules', 'ماژول‌ها'), tr('Manage MITM processing modules', 'مدیریت ماژول‌های پردازش MITM'), () => _showToolDetails('Modules', 'ماژول‌ها', 'MITM modules and their detailed configuration require the proxy core module interface.', 'ماژول‌های MITM و تنظیمات جزئی آن‌ها به رابط ماژول موتور پروکسی نیاز دارند.')),
      _toolTile(Icons.language, tr('Hostname', 'نام میزبان'), tr('Hostname matching and overrides', 'تطبیق و بازنویسی نام میزبان'), () => _showToolDetails('Hostname', 'نام میزبان', 'Hostname rules and overrides are engine-managed configuration.', 'قوانین و بازنویسی نام میزبان توسط موتور مدیریت می‌شوند.')),
      _toolTile(Icons.tune, tr('Options', 'گزینه‌ها'), tr('Advanced MITM behavior', 'رفتار پیشرفته MITM'), () => _showToolDetails('Options', 'گزینه‌ها', 'Advanced MITM options will be exposed with validation and safe defaults after native support is added.', 'گزینه‌های پیشرفته MITM پس از افزودن پشتیبانی بومی همراه با اعتبارسنجی و مقادیر امن ارائه می‌شوند.')),
    ]),
    _toolsGroup(tr('Settings', 'تنظیمات'), [
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
      _toolTile(Icons.palette_outlined, tr('Theme', 'پوسته'), tr('PlusVPN color theme', 'پوسته رنگی PlusVPN'), () => _showToolDetails('Theme', 'پوسته', 'PlusVPN currently uses its approved pale rose background, cream cards and red accent palette. Theme presets and persistence can be added later.', 'فعلاً رنگ‌بندی تأییدشده PlusVPN شامل پس‌زمینه صورتی روشن، کارت کرم و رنگ تأکیدی قرمز است. پوسته‌های دیگر و ذخیره‌سازی در آینده اضافه می‌شوند.')),
      _toolTile(Icons.backup_outlined, tr('Backup and restore', 'پشتیبان‌گیری و بازیابی'), tr('Export or restore app settings and profiles', 'خروجی و بازیابی تنظیمات و پروفایل‌ها'), () => _showToolDetails('Backup and restore', 'پشتیبان‌گیری و بازیابی', 'A full backup must include profiles, app preferences and groups. Current profile export is available; complete settings backup/restore is not yet implemented.', 'نسخه پشتیبان کامل باید پروفایل‌ها، تنظیمات برنامه و گروه‌ها را شامل شود. خروجی پروفایل فعلی موجود است؛ پشتیبان‌گیری و بازیابی کامل تنظیمات هنوز پیاده‌سازی نشده.')),
      _toolTile(Icons.settings_outlined, tr('General', 'عمومی'), tr('Startup, notifications and app behavior', 'شروع برنامه، اعلان‌ها و رفتار عمومی'), () => _showToolDetails('General', 'عمومی', 'General preferences planned: startup behavior, notifications, language, confirmation prompts and diagnostic logging.', 'تنظیمات عمومی شامل رفتار شروع، اعلان‌ها، زبان، تأیید عملیات و گزارش خطا در نظر گرفته شده است.')),
      _toolTile(Icons.keyboard_outlined, tr('Hotkey', 'میانبر صفحه‌کلید'), tr('Keyboard shortcut configuration', 'تنظیم میانبرهای صفحه‌کلید'), () => _showToolDetails('Hotkey', 'میانبر صفحه‌کلید', 'FlClash includes configurable desktop hotkeys. PlusVPN will show this only on supported platforms after keyboard shortcut handling is added.', 'FlClash میانبرهای قابل تنظیم دسکتاپ دارد. در PlusVPN پس از افزودن پشتیبانی میانبر، این گزینه در پلتفرم‌های سازگار فعال می‌شود.')),
      _toolTile(Icons.developer_mode, tr('Developer mode', 'حالت توسعه‌دهنده'), tr('Diagnostics and advanced developer options', 'عیب‌یابی و گزینه‌های پیشرفته توسعه'), () => _showToolDetails('Developer mode', 'حالت توسعه‌دهنده', 'Developer options should include diagnostic logs, core version, configuration validation and safe troubleshooting actions. Not enabled as a privileged mode yet.', 'گزینه‌های توسعه باید گزارش تشخیصی، نسخه هسته، اعتبارسنجی پیکربندی و ابزار عیب‌یابی امن را شامل شود. هنوز حالت دارای دسترسی ویژه فعال نشده است.')),
    ]),
    _toolsGroup(tr('Other', 'سایر'), [
      _toolTile(Icons.gavel, tr('Disclaimer', 'سلب مسئولیت'), tr('Privacy, security and usage notice', 'اطلاعیه حریم خصوصی، امنیت و استفاده'), () => _showToolDetails('Disclaimer', 'سلب مسئولیت', 'PlusVPN is a client interface in development. VPN protection depends on a working native tunnel; do not assume traffic is protected while the engine is unavailable.', 'PlusVPN در حال توسعه است. حفاظت VPN به تونل بومی فعال وابسته است؛ تا زمان در دسترس نبودن موتور، ترافیک را محافظت‌شده فرض نکنید.')),
      _toolTile(Icons.info_outline, tr('About', 'درباره'), tr('Version and project status', 'نسخه و وضعیت پروژه'), () => _showToolDetails('About PlusVPN', 'درباره PlusVPN', 'PlusVPN Flutter client prototype. Native VPN engine, production traffic counters and several advanced tools remain under development.', 'نمونه کلاینت Flutter پروژه PlusVPN. موتور بومی VPN، شمارنده‌های ترافیک واقعی و چند ابزار پیشرفته همچنان در حال توسعه‌اند.')),
    ]),
  ]);

  Widget _toolsGroup(String title, List<Widget> items) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(left: 12, bottom: 10), child: Text(title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF6B4E54)))),
      panel(Column(children: items)),
    ]),
  );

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
    decoration: BoxDecoration(color: const Color(0xFFF3F5FF), borderRadius: BorderRadius.circular(18)),
    child: Row(children: [
      Icon(icon, color: const Color(0xFF526DDB), size: 21),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
      ])),
    ]),
  );

  Widget _actionRow(IconData icon, String label, VoidCallback action, {bool destructive = false}) =>
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: destructive ? const Color(0xFFED1844) : const Color(0xFF526DDB)),
      title: Text(label, style: TextStyle(color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: FontWeight.w600)),
      trailing: const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget _toolTile(IconData icon, String title, String subtitle, VoidCallback action, {Widget? trailing}) =>
    ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      leading: Container(width: 42, height: 42,
        decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: const Color(0xFF526DDB))),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget panel(Widget child) => Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30), boxShadow: [BoxShadow(color: Colors.black.withOpacity(.05), blurRadius: 18, offset: const Offset(0,7))]), child: child);
  Widget pill(String text, {Color color = const Color(0xFFE9ECFF)}) => Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(24)), child: Text(text));
  Widget heading(IconData icon, String text) => Row(children: [Icon(icon), const SizedBox(width: 10), Text(text, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold))]);
  String _formatTrafficRate(num value) => value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(2)} MB/s' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB/s' : '${value.toStringAsFixed(0)} B/s';
  String _formatTrafficTotal(num value) => value >= 1024 * 1024 * 1024 ? '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB' : value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(1)} MB' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB' : '${value.toStringAsFixed(0)} B';
  Widget speedCard(IconData icon, String text, {bool red = false, String value = '0 B/s', String total = '0 B'}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      Text(value, style: const TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      Text('Total $total', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      const SizedBox(height: 4),
      SizedBox(height: 42, width: double.infinity,
        child: CustomPaint(painter: TrafficSparklinePainter(
          color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB),
        ))),
    ]),
  );
  Widget mode(String text, IconData icon, bool active) => Expanded(child: Container(margin: const EdgeInsets.symmetric(horizontal: 3), padding: const EdgeInsets.symmetric(vertical: 14), decoration: BoxDecoration(color: active ? const Color(0xFF526DDB) : const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)), child: Column(children: [Icon(icon, color: active ? Colors.white : Colors.indigo), Text(text, style: TextStyle(color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w600))])));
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

    final thickness = side * .19;
    final arm = side * .64;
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
    canvas.translate(side * .025, side * .035);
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
    child: Text(emoji, style: TextStyle(fontSize: height * .78, height: 1), textAlign: TextAlign.center),
  );
}


class TrafficSparklinePainter extends CustomPainter {
  TrafficSparklinePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Until native tunnel traffic counters are integrated, render a neutral
    // baseline instead of inventing fluctuating network-speed measurements.
    final baseline = size.height - 5;
    final line = Paint()
      ..color = color.withOpacity(.55)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(0, baseline)
      ..lineTo(size.width, baseline);
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant TrafficSparklinePainter oldDelegate) => oldDelegate.color != color;
}
,
        multiLine: true,
      ).hasMatch(content);
      final hasPrivateKey = RegExp(
        r'^\s*PrivateKey\s*=\s*\S+',
        multiLine: true,
      ).hasMatch(content);
      return hasInterface && hasPeer && hasPrivateKey;
    }
    if (format == 'links' || _decodedShareLinkSubscription(content) != null) {
      return _decodedShareLinkSubscription(content) != null;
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
    setState(() {
      _profileContent = edited;
      _refreshConfigurations(edited, _profileFormat);
    });
    await _persistProfile();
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
    final link = _subscriptionLink();
    if (link == null) {
      showPlusVpnMessage(tr(
        'No subscription URL was found in this profile',
        'آدرس اشتراکی در این پروفایل پیدا نشد',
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
        : _profileFormat == 'conf' ? 'conf' : 'yaml';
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

  Future<void> _testConfigurationTcpPing(int index) async {
    if (index < 0 || index >= _configurations.length) return;
    final config = _configurations[index];
    final host = config['host'];
    final port = int.tryParse(config['port'] ?? '');
    if (host == null || port == null || port < 1 || port > 65535) {
      showPlusVpnMessage(tr('No server/port found in this config for a TCP endpoint test', 'آدرس سرور یا پورت معتبر در این کانفیگ برای تست TCP پیدا نشد'));
      return;
    }
    if (mounted) setState(() => config['ping'] = tr('Testing…', 'در حال تست…'));
    final stopwatch = Stopwatch()..start();
    try {
      final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 4));
      stopwatch.stop();
      socket.destroy();
      if (!mounted) return;
      setState(() => config['ping'] = '${stopwatch.elapsedMilliseconds} ms');
      showPlusVpnMessage(tr('TCP endpoint responded in ${stopwatch.elapsedMilliseconds} ms', 'پاسخ TCP مقصد در ${stopwatch.elapsedMilliseconds} میلی‌ثانیه دریافت شد'));
    } on SocketException catch (_) {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Failed', 'ناموفق'));
      showPlusVpnMessage(tr('TCP connection failed for this endpoint', 'اتصال TCP به این مقصد ناموفق بود'));
    } on TimeoutException {
      if (!mounted) return;
      setState(() => config['ping'] = tr('Timeout', 'پایان مهلت'));
      showPlusVpnMessage(tr('TCP test timed out after 4 seconds', 'تست TCP پس از ۴ ثانیه به پایان مهلت رسید'));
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
        showPlusVpnMessage(tr('TCP ping for this config requires the native proxy engine', 'پینگ TCP این کانفیگ به موتور بومی پروکسی نیاز دارد'));
        return;
      case 8:
        showPlusVpnMessage(tr('Real delay for this config requires an active native tunnel', 'تأخیر واقعی این کانفیگ به تونل بومی فعال نیاز دارد'));
        return;
      case 3:
        showPlusVpnMessage(tr('Per-config editing needs a config-specific parser/editor', 'ویرایش مستقل کانفیگ به ویرایشگر اختصاصی نیاز دارد'));
        return;
      case 0:
      case 1:
      case 2:
      case 5:
      case 6:
        showPlusVpnMessage(tr('This action needs individual config share/export/group support', 'این عملیات به پشتیبانی مستقل اشتراک‌گذاری، خروجی یا گروه‌بندی نیاز دارد'));
        return;
    }
  }

  void _handleProfileAction(int action) {
    switch (action) {
      case 2:
        _copySubscriptionLink();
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
      default:
        final labelsFa = [
          'اشتراک‌گذاری', 'اشتراک‌گذاری از طریق QR', 'کپی لینک اشتراک',
          'ویرایش', 'تغییر نام', 'انتقال به گروه', 'خروجی به عنوان فایل',
          'پینگ TCP', 'تأخیر واقعی', 'حذف',
        ];
        final labelsEn = [
          'Share', 'Share via QR', 'Copy subscription link', 'Edit',
          'Rename', 'Move to group', 'Export as file', 'TCP ping',
          'Real delay', 'Delete',
        ];
        // Remaining actions need subscription metadata, a profile parser,
        // export/share support or a running proxy engine.
        showPlusVpnMessage(persian ? labelsFa[action] : labelsEn[action]);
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
      _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to group'),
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
    setState(() {
      selectedProfile = name;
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
          Text(tr('Supports direct YAML, JSON or WireGuard .conf text URLs. Proxy-link subscriptions such as VLESS/VMess need a compatible proxy engine.', 'لینک مستقیم متن YAML، JSON یا WireGuard conf پشتیبانی می‌شود. اشتراک‌های لینک پروکسی مثل VLESS/VMess به موتور سازگار نیاز دارند.'),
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
      var format = uri.path.toLowerCase().endsWith('.json') ? 'json'
          : uri.path.toLowerCase().endsWith('.conf') ? 'conf' : 'yaml';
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
      allowedExtensions: ['yaml', 'yml', 'json', 'conf'],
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
    final format = extension == 'json' ? 'json' : extension == 'conf' ? 'conf' : 'yaml';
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
    final format = content.startsWith('[Interface]') ? 'conf' : content.trimLeft().startsWith('{') ? 'json' : 'yaml';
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
    final format = text.startsWith('[Interface]') ? 'conf' : text.startsWith('{') ? 'json' : 'yaml';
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
          ListTile(leading: const Icon(Icons.folder_open, color: Color(0xFF526DDB)), title: Text(tr('Choose file from device', 'انتخاب فایل از گوشی')), subtitle: Text(tr('YAML, JSON or WireGuard .conf', 'فایل YAML، JSON یا WireGuard conf')), onTap: () { Navigator.pop(ctx); importProfile(); }),
          ListTile(leading: const Icon(Icons.content_paste, color: Color(0xFF526DDB)), title: Text(tr('Import from clipboard', 'وارد کردن از کلیپ‌بورد')), subtitle: Text(tr('Copy a profile text, then import it', 'متن پروفایل را کپی و وارد کنید')), onTap: () { Navigator.pop(ctx); _importFromClipboard(); }),
          ListTile(leading: const Icon(Icons.link, color: Color(0xFF526DDB)), title: Text(tr('Import from URL', 'وارد کردن از لینک')), subtitle: Text(tr('Download profile or subscription file', 'دریافت فایل پروفایل یا اشتراک')), onTap: () { Navigator.pop(ctx); _importProfileFromUrl(); }),
          ListTile(leading: const Icon(Icons.edit_note, color: Color(0xFF526DDB)), title: Text(tr('Paste profile content', 'چسباندن محتوای پروفایل')), subtitle: Text(tr('Paste YAML, JSON or WireGuard config manually', 'چسباندن دستی محتوای YAML، JSON یا WireGuard')), onTap: () { Navigator.pop(ctx); _pasteProfileContent(); }),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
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
        Positioned(left: 105, top: 105, child: Opacity(
          opacity: .43,
          child: CountryFlag(emoji: _flagEmoji(_selectedCountryCode), width: 190, height: 72),
        )),
        Positioned(left: 30, top: 112, child: IgnorePointer(child: AnimatedOpacity(
          opacity: connected ? 1 : 0,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut,
          child: const PlusVpnMark(size: 70),
        ))),
        Positioned(left: 30, top: 195, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Run time','زمان اجرا')), const Text('—', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
        ])),
        Positioned(right: 20, top: 64, child: Column(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeInOut,
            width: (MediaQuery.sizeOf(context).width * .16).clamp(56.0, 62.0).toDouble(),
            height: (MediaQuery.sizeOf(context).width * .16).clamp(56.0, 62.0).toDouble(),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF1677F2),
              boxShadow: [BoxShadow(
                color: (connected ? const Color(0xFF16A765) : const Color(0xFF526DDB)).withOpacity(connected ? .34 : .18),
                blurRadius: connected ? 28 : 12,
                spreadRadius: connected ? 12 : 7,
              )],
            ),
            child: Material(color: Colors.transparent, child: InkWell(
              customBorder: const CircleBorder(),
              onTap: (_tunnelRequestInProgress || !_tunnelStateKnown) ? null : _toggleTunnel,
              child: Icon(
                _tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new,
                color: Colors.white,
                size: (MediaQuery.sizeOf(context).width * .055).clamp(19.0, 21.0).toDouble(),
              ),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'), value: _formatTrafficRate(_liveStats?.uploadSpeed ?? 0), total: _formatTrafficTotal(_liveStats?.uploadTotal ?? 0))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true, value: _formatTrafficRate(_liveStats?.downloadSpeed ?? 0), total: _formatTrafficTotal(_liveStats?.downloadTotal ?? 0)))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _showDashboardQuickSheet(profiles: true),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
          )),
          IconButton(tooltip: tr('Quick profile access', 'دسترسی سریع پروفایل‌ها'), onPressed: () => _showDashboardQuickSheet(profiles: true), icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFF526DDB))),
          profileMenu(),
        ]),
        Text(tr('Selected profile file','فایل پروفایل انتخاب‌شده')),
        TextButton.icon(onPressed: importProfile, icon: const Icon(Icons.file_open), label: Text(tr('Import profile','وارد کردن پروفایل'))),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [count('1', tr('Groups','گروه‌ها')), count(_configurations.length.toString(), tr('Proxies','پروکسی‌ها')), count('8', tr('Rules','قوانین'))]),
      ])),
      if (_configurations.isNotEmpty) ...[
        const SizedBox(height: 16),
        panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: heading(Icons.dns_outlined, tr('Proxies', 'پروکسی‌ها'))),
            IconButton(tooltip: tr('Quick proxy access', 'دسترسی سریع پروکسی‌ها'), onPressed: () => _showDashboardQuickSheet(profiles: false), icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFF526DDB))),
            Text('${_configurations.length} ${tr('available', 'موجود')}',
              style: const TextStyle(fontSize: 12, color: Colors.blueGrey, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F5FF),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(children: [
              CountryFlag(emoji: _flagEmoji(_configurations[_selectedConfigurationIndex]['country']), width: 46, height: 30),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_configurations[_selectedConfigurationIndex]['name']!,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                Text(tr('Selected proxy', 'پروکسی انتخاب‌شده'),
                  style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
              ])),
              pill('— ms'),
              const SizedBox(width: 6),
              const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 20),
            ]),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            if (i != _selectedConfigurationIndex)
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFF),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(children: [
                    CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 38, height: 25),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text('— ms', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                    const SizedBox(width: 8),
                    const Icon(Icons.radio_button_unchecked, color: Colors.blueGrey, size: 19),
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
        _emptyState(Icons.hub_outlined, tr('VPN Hub', 'مرکز سرویس‌ها'), tr('WARP and Mozilla VPN services will appear here', 'سرویس‌های WARP و Mozilla VPN اینجا اضافه می‌شوند')),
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

  Widget _sectionHeader(IconData icon, String title, String subtitle) =>
    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 44, height: 44,
        decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(14)),
        child: Icon(icon, color: const Color(0xFF526DDB))),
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

  void _showMozillaTestInfo() {
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr('Mozilla VPN location test', 'تست مکان موزیلا VPN')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Text(_flagEmoji(_mozillaCountry), style: const TextStyle(fontSize: 28)), const SizedBox(width: 10), Expanded(child: Text(_mozillaCountry, style: const TextStyle(fontWeight: FontWeight.w800)))]),
        const SizedBox(height: 12),
        Text(tr('Bridge’s reference workflow measures location latency from an active Firefox VPN tunnel. Mozilla sign-in, server discovery and native core are not yet integrated in PlusVPN, so no fabricated ping is displayed.', 'در روند Bridge، تأخیر مکان از داخل تونل فعال Firefox VPN سنجیده می‌شود. ورود موزیلا، دریافت سرورها و هسته بومی هنوز در PlusVPN متصل نیست؛ بنابراین عدد پینگ ساختگی نمایش داده نمی‌شود.')),
        const SizedBox(height: 12),
        Text(tr('Current state: preview only', 'وضعیت فعلی: پیش‌نمایش رابط'), style: const TextStyle(color: Color(0xFFED1844), fontWeight: FontWeight.w700)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close', 'بستن')))],
    ));
  }

  Future<void> _showMozillaLocations() async {
    const locations = <Map<String, String>>[
      {'code':'DE','name':'Germany','fa':'آلمان','city':'Frankfurt'},
      {'code':'US','name':'United States','fa':'ایالات متحده','city':'New York'},
      {'code':'GB','name':'United Kingdom','fa':'بریتانیا','city':'London'},
      {'code':'FR','name':'France','fa':'فرانسه','city':'Paris'},
      {'code':'NL','name':'Netherlands','fa':'هلند','city':'Amsterdam'},
      {'code':'CA','name':'Canada','fa':'کانادا','city':'Toronto'},
      {'code':'CH','name':'Switzerland','fa':'سوئیس','city':'Zurich'},
      {'code':'SE','name':'Sweden','fa':'سوئد','city':'Stockholm'},
      {'code':'ES','name':'Spain','fa':'اسپانیا','city':'Madrid'},
      {'code':'IT','name':'Italy','fa':'ایتالیا','city':'Milan'},
      {'code':'JP','name':'Japan','fa':'ژاپن','city':'Tokyo'},
      {'code':'SG','name':'Singapore','fa':'سنگاپور','city':'Singapore'},
    ];
    final chosen = await showModalBottomSheet<String>(context: context, isScrollControlled: true,
      backgroundColor: const Color(0xFFFFF9F7), builder: (ctx) => SafeArea(child: SizedBox(height: MediaQuery.of(ctx).size.height * .72,
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(18), child: Row(children: [
            Expanded(child: Text(tr('Mozilla VPN locations', 'مکان‌های موزیلا VPN'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            Text(tr('Account required', 'نیازمند حساب'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
          ])),
          const Divider(height: 1),
          Expanded(child: ListView.builder(itemCount: locations.length, itemBuilder: (ctx, i) {
            final item = locations[i];
            final code = item['code']!;
            return ListTile(leading: Text(_flagEmoji(code), style: const TextStyle(fontSize: 28)),
              title: Text(tr(item['name']!, item['fa']!)), subtitle: Text(item['city']!),
              trailing: code == _mozillaCountry ? const Icon(Icons.check_circle, color: Color(0xFFED1844)) : const Icon(Icons.chevron_right),
              onTap: () => Navigator.pop(ctx, code));
          })),
          Padding(padding: const EdgeInsets.all(14), child: Text(tr('Location list is a UI preview; actual server locations and ping require a signed-in Mozilla account and engine access.', 'این فهرست پیش‌نمایش رابط است؛ مکان‌های واقعی سرور و پینگ به ورود حساب موزیلا و دسترسی موتور نیاز دارند.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey))),
        ]))));
    if (chosen != null && mounted) setState(() => _mozillaCountry = chosen);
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
          Text(tr('Mozilla VPN / Firefox VPN', 'موزیلا VPN / فایرفاکس VPN'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          Text(tr('Account-based locations and endpoint details', 'مکان‌های وابسته به حساب و جزئیات اتصال'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
        ])),
        Text(_flagEmoji(_mozillaCountry), style: const TextStyle(fontSize: 27)),
      ]),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton.icon(onPressed: _showMozillaLocations, icon: const Icon(Icons.flag_outlined), label: Text(tr('Locations & details', 'کشورها و جزئیات')))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(onPressed: () => _showMozillaTestInfo(), icon: const Icon(Icons.network_ping), label: Text(tr('Test locations', 'تست مکان‌ها')))),
      ]),
      const SizedBox(height: 8),
      Text(tr('Inspired by Bridge: account, location, quota and ping testing. Real availability requires Mozilla authentication and native integration.', 'با الهام از Bridge: حساب، مکان، سهمیه و تست پینگ. دسترسی واقعی به احراز هویت موزیلا و یکپارچه‌سازی Native نیاز دارد.'), style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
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
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2, crossAxisSpacing: 10, mainAxisSpacing: 10,
              childAspectRatio: 1.48,
            ),
            itemBuilder: (context, tile) {
              final i = visible[tile];
              final selected = i == _selectedConfigurationIndex;
              return InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: () => setState(() => _selectedConfigurationIndex = i),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: selected ? const Color(0xFFF9E8EB) : const Color(0xFFF5E9EA),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: selected ? const Color(0xFFED1844) : const Color(0xFFEFE1E4)),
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
                          _profileMenuItem(3, Icons.edit, 'ویرایش', 'Edit'),
                          _profileMenuItem(4, Icons.drive_file_rename_outline, 'تغییر نام', 'Rename'),
                          _profileMenuItem(5, Icons.drive_file_move_outline, 'انتقال به گروه', 'Move to group'),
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
      Expanded(child: Text(tr('Selecting an item changes the dashboard flag. Tunnel routing is not connected to this selector yet.',
        'انتخاب هر مورد پرچم داشبورد را تغییر می‌دهد؛ انتخاب مسیر هنوز به موتور تونل متصل نیست.'),
        style: const TextStyle(fontSize: 12, color: Colors.blueGrey))),
    ])),
  ]);

  Widget _profilesTab() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [Expanded(child: Text('${_savedProfiles.length} ${tr('saved profiles', 'پروفایل ذخیره‌شده')}', style: const TextStyle(color: Colors.blueGrey))), TextButton.icon(onPressed: _showSavedProfiles, icon: const Icon(Icons.swap_horiz), label: Text(tr('Switch profile', 'تغییر پروفایل')))]),
    const SizedBox(height: 8),
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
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
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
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
                  decoration: const InputDecoration(hintText: 'tls://1.1.1.1\nhttps://dns.google/dns-query', border: OutlineInputBorder())),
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
                final servers = dnsController.text.split(';').map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
                try {
                  await SingBox.instance.saveRoutingRules(rules.copyWith(dnsServers: servers, mode: mode, bypassLan: bypassLan, blockAds: blockAds));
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
      _toolTile(Icons.swap_vert, tr('Requests', 'درخواست‌ها'), tr('Inspect connection requests when engine support is available', 'مشاهده درخواست‌های اتصال با پشتیبانی موتور شبکه'), () => _showToolDetails('Requests', 'درخواست‌ها', 'Connection request history and per-request details require the native proxy core.', 'تاریخچه درخواست‌ها و جزئیات هر درخواست به هسته بومی پروکسی نیاز دارد.')),
      _toolTile(Icons.memory, tr('Resources', 'منابع'), tr('Manage routing and geo databases', 'مدیریت منابع مسیریابی و پایگاه‌های Geo'), () => _showToolDetails('Resources', 'منابع', 'GeoIP, GeoSite and rule resources are managed by the proxy engine. PlusVPN will expose update status and manual refresh after engine integration.', 'منابع GeoIP، GeoSite و قوانین توسط موتور پروکسی مدیریت می‌شوند. پس از اتصال موتور، وضعیت و به‌روزرسانی دستی اضافه می‌شود.')),
      _toolTile(Icons.pie_chart_outline, tr('Traffic usage', 'مصرف ترافیک'), tr('Upload, download and session totals', 'آمار ارسال، دریافت و مصرف نشست'), () => _showToolDetails('Traffic usage', 'مصرف ترافیک', 'Live counters and session history need native tunnel traffic statistics; no simulated values are shown.', 'آمار زنده و تاریخچه نشست به شمارنده‌های ترافیک تونل بومی نیاز دارد؛ مقدار شبیه‌سازی‌شده نمایش داده نمی‌شود.')),
    ]),
    _toolsGroup(tr('Core', 'هسته شبکه'), [
      _toolTile(Icons.vpn_key, tr('Network', 'شبکه'), tr('Ports, routing, TUN and network behavior', 'پورت‌ها، مسیریابی، TUN و رفتار شبکه'), () => _showToolDetails('Network', 'شبکه', 'Core network settings include mixed/http/socks ports, TUN mode, routing, IPv6 and connection behavior. Changes are UI-only until the native core is connected.', 'تنظیمات شبکه شامل پورت‌های Mixed/HTTP/SOCKS، حالت TUN، مسیریابی، IPv6 و رفتار اتصال است. تغییرات تا اتصال هسته بومی صرفاً رابط کاربری هستند.')),
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), _showDnsSettingsDialog),
      _toolTile(Icons.admin_panel_settings, tr('Access control', 'کنترل دسترسی'), tr('Choose which apps use the VPN', 'انتخاب برنامه‌های عبوری از VPN'), () => _showToolDetails('Access control', 'کنترل دسترسی', 'Android app-level include/exclude routing requires native VPN service and package selection permissions.', 'مسیریابی انتخابی برنامه‌های اندروید به سرویس VPN بومی و مجوز انتخاب بسته‌ها نیاز دارد.')),
      _toolTile(Icons.devices, tr('Tailscale', 'Tailscale'), tr('Status, devices and inbound options', 'وضعیت، دستگاه‌ها و تنظیمات ورودی'), () => _showToolDetails('Tailscale', 'Tailscale', 'Tailscale status, device list, inbound configuration and integration controls are listed for future native/core integration.', 'وضعیت Tailscale، فهرست دستگاه‌ها، تنظیمات Inbound و کنترل‌های یکپارچه‌سازی برای اتصال موتور در نظر گرفته شده‌اند.')),
    ]),
    _toolsGroup(tr('MITM', 'MITM'), [
      _toolTile(Icons.lock_outline, tr('HTTPS decryption', 'رمزگشایی HTTPS'), tr('Toggle HTTPS interception (requires trusted certificate)', 'فعال‌سازی رهگیری HTTPS (نیازمند گواهی معتبر)'), () => _showToolDetails('HTTPS decryption', 'رمزگشایی HTTPS', 'HTTPS interception is security-sensitive and must remain off until a certificate is explicitly installed and the user enables it. Native MITM support is not integrated.', 'رهگیری HTTPS حساسیت امنیتی دارد و تا نصب گواهی و فعال‌سازی صریح کاربر باید خاموش بماند. پشتیبانی MITM بومی هنوز متصل نیست.')),
      _toolTile(Icons.verified_user_outlined, tr('Certificate', 'گواهی'), tr('Install and inspect MITM certificate', 'نصب و بررسی گواهی MITM'), () => _showToolDetails('Certificate', 'گواهی', 'Certificate generation, installation and trust status require native certificate management. Android user certificates do not automatically apply to every app.', 'ساخت، نصب و وضعیت اعتماد گواهی به مدیریت بومی گواهی نیاز دارد. گواهی کاربر اندروید لزوماً برای همه برنامه‌ها معتبر نیست.')),
      _toolTile(Icons.extension_outlined, tr('Modules', 'ماژول‌ها'), tr('Manage MITM processing modules', 'مدیریت ماژول‌های پردازش MITM'), () => _showToolDetails('Modules', 'ماژول‌ها', 'MITM modules and their detailed configuration require the proxy core module interface.', 'ماژول‌های MITM و تنظیمات جزئی آن‌ها به رابط ماژول موتور پروکسی نیاز دارند.')),
      _toolTile(Icons.language, tr('Hostname', 'نام میزبان'), tr('Hostname matching and overrides', 'تطبیق و بازنویسی نام میزبان'), () => _showToolDetails('Hostname', 'نام میزبان', 'Hostname rules and overrides are engine-managed configuration.', 'قوانین و بازنویسی نام میزبان توسط موتور مدیریت می‌شوند.')),
      _toolTile(Icons.tune, tr('Options', 'گزینه‌ها'), tr('Advanced MITM behavior', 'رفتار پیشرفته MITM'), () => _showToolDetails('Options', 'گزینه‌ها', 'Advanced MITM options will be exposed with validation and safe defaults after native support is added.', 'گزینه‌های پیشرفته MITM پس از افزودن پشتیبانی بومی همراه با اعتبارسنجی و مقادیر امن ارائه می‌شوند.')),
    ]),
    _toolsGroup(tr('Settings', 'تنظیمات'), [
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () { setState(() { persian = !persian; if (!hasProfile) selectedProfile = persian ? 'پروفایلی انتخاب نشده' : 'No profile selected'; }); _persistLanguage(); }, trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
      _toolTile(Icons.palette_outlined, tr('Theme', 'پوسته'), tr('PlusVPN color theme', 'پوسته رنگی PlusVPN'), () => _showToolDetails('Theme', 'پوسته', 'PlusVPN currently uses its approved pale rose background, cream cards and red accent palette. Theme presets and persistence can be added later.', 'فعلاً رنگ‌بندی تأییدشده PlusVPN شامل پس‌زمینه صورتی روشن، کارت کرم و رنگ تأکیدی قرمز است. پوسته‌های دیگر و ذخیره‌سازی در آینده اضافه می‌شوند.')),
      _toolTile(Icons.backup_outlined, tr('Backup and restore', 'پشتیبان‌گیری و بازیابی'), tr('Export or restore app settings and profiles', 'خروجی و بازیابی تنظیمات و پروفایل‌ها'), () => _showToolDetails('Backup and restore', 'پشتیبان‌گیری و بازیابی', 'A full backup must include profiles, app preferences and groups. Current profile export is available; complete settings backup/restore is not yet implemented.', 'نسخه پشتیبان کامل باید پروفایل‌ها، تنظیمات برنامه و گروه‌ها را شامل شود. خروجی پروفایل فعلی موجود است؛ پشتیبان‌گیری و بازیابی کامل تنظیمات هنوز پیاده‌سازی نشده.')),
      _toolTile(Icons.settings_outlined, tr('General', 'عمومی'), tr('Startup, notifications and app behavior', 'شروع برنامه، اعلان‌ها و رفتار عمومی'), () => _showToolDetails('General', 'عمومی', 'General preferences planned: startup behavior, notifications, language, confirmation prompts and diagnostic logging.', 'تنظیمات عمومی شامل رفتار شروع، اعلان‌ها، زبان، تأیید عملیات و گزارش خطا در نظر گرفته شده است.')),
      _toolTile(Icons.keyboard_outlined, tr('Hotkey', 'میانبر صفحه‌کلید'), tr('Keyboard shortcut configuration', 'تنظیم میانبرهای صفحه‌کلید'), () => _showToolDetails('Hotkey', 'میانبر صفحه‌کلید', 'FlClash includes configurable desktop hotkeys. PlusVPN will show this only on supported platforms after keyboard shortcut handling is added.', 'FlClash میانبرهای قابل تنظیم دسکتاپ دارد. در PlusVPN پس از افزودن پشتیبانی میانبر، این گزینه در پلتفرم‌های سازگار فعال می‌شود.')),
      _toolTile(Icons.developer_mode, tr('Developer mode', 'حالت توسعه‌دهنده'), tr('Diagnostics and advanced developer options', 'عیب‌یابی و گزینه‌های پیشرفته توسعه'), () => _showToolDetails('Developer mode', 'حالت توسعه‌دهنده', 'Developer options should include diagnostic logs, core version, configuration validation and safe troubleshooting actions. Not enabled as a privileged mode yet.', 'گزینه‌های توسعه باید گزارش تشخیصی، نسخه هسته، اعتبارسنجی پیکربندی و ابزار عیب‌یابی امن را شامل شود. هنوز حالت دارای دسترسی ویژه فعال نشده است.')),
    ]),
    _toolsGroup(tr('Other', 'سایر'), [
      _toolTile(Icons.gavel, tr('Disclaimer', 'سلب مسئولیت'), tr('Privacy, security and usage notice', 'اطلاعیه حریم خصوصی، امنیت و استفاده'), () => _showToolDetails('Disclaimer', 'سلب مسئولیت', 'PlusVPN is a client interface in development. VPN protection depends on a working native tunnel; do not assume traffic is protected while the engine is unavailable.', 'PlusVPN در حال توسعه است. حفاظت VPN به تونل بومی فعال وابسته است؛ تا زمان در دسترس نبودن موتور، ترافیک را محافظت‌شده فرض نکنید.')),
      _toolTile(Icons.info_outline, tr('About', 'درباره'), tr('Version and project status', 'نسخه و وضعیت پروژه'), () => _showToolDetails('About PlusVPN', 'درباره PlusVPN', 'PlusVPN Flutter client prototype. Native VPN engine, production traffic counters and several advanced tools remain under development.', 'نمونه کلاینت Flutter پروژه PlusVPN. موتور بومی VPN، شمارنده‌های ترافیک واقعی و چند ابزار پیشرفته همچنان در حال توسعه‌اند.')),
    ]),
  ]);

  Widget _toolsGroup(String title, List<Widget> items) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(left: 12, bottom: 10), child: Text(title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF6B4E54)))),
      panel(Column(children: items)),
    ]),
  );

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
    decoration: BoxDecoration(color: const Color(0xFFF3F5FF), borderRadius: BorderRadius.circular(18)),
    child: Row(children: [
      Icon(icon, color: const Color(0xFF526DDB), size: 21),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
      ])),
    ]),
  );

  Widget _actionRow(IconData icon, String label, VoidCallback action, {bool destructive = false}) =>
    ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: destructive ? const Color(0xFFED1844) : const Color(0xFF526DDB)),
      title: Text(label, style: TextStyle(color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: FontWeight.w600)),
      trailing: const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget _toolTile(IconData icon, String title, String subtitle, VoidCallback action, {Widget? trailing}) =>
    ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      leading: Container(width: 42, height: 42,
        decoration: BoxDecoration(color: const Color(0xFFE9ECFF), borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: const Color(0xFF526DDB))),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      trailing: trailing ?? const Icon(Icons.chevron_right, color: Colors.blueGrey),
      onTap: action,
    );

  Widget panel(Widget child) => Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30), boxShadow: [BoxShadow(color: Colors.black.withOpacity(.05), blurRadius: 18, offset: const Offset(0,7))]), child: child);
  Widget pill(String text, {Color color = const Color(0xFFE9ECFF)}) => Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(24)), child: Text(text));
  Widget heading(IconData icon, String text) => Row(children: [Icon(icon), const SizedBox(width: 10), Text(text, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold))]);
  String _formatTrafficRate(num value) => value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(2)} MB/s' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB/s' : '${value.toStringAsFixed(0)} B/s';
  String _formatTrafficTotal(num value) => value >= 1024 * 1024 * 1024 ? '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB' : value >= 1024 * 1024 ? '${(value / (1024 * 1024)).toStringAsFixed(1)} MB' : value >= 1024 ? '${(value / 1024).toStringAsFixed(1)} KB' : '${value.toStringAsFixed(0)} B';
  Widget speedCard(IconData icon, String text, {bool red = false, String value = '0 B/s', String total = '0 B'}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      Text(value, style: const TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      Text('Total $total', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
      const SizedBox(height: 4),
      SizedBox(height: 42, width: double.infinity,
        child: CustomPaint(painter: TrafficSparklinePainter(
          color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB),
        ))),
    ]),
  );
  Widget mode(String text, IconData icon, bool active) => Expanded(child: Container(margin: const EdgeInsets.symmetric(horizontal: 3), padding: const EdgeInsets.symmetric(vertical: 14), decoration: BoxDecoration(color: active ? const Color(0xFF526DDB) : const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)), child: Column(children: [Icon(icon, color: active ? Colors.white : Colors.indigo), Text(text, style: TextStyle(color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w600))])));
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

    final thickness = side * .19;
    final arm = side * .64;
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
    canvas.translate(side * .025, side * .035);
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
    child: Text(emoji, style: TextStyle(fontSize: height * .78, height: 1), textAlign: TextAlign.center),
  );
}


class TrafficSparklinePainter extends CustomPainter {
  TrafficSparklinePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Until native tunnel traffic counters are integrated, render a neutral
    // baseline instead of inventing fluctuating network-speed measurements.
    final baseline = size.height - 5;
    final line = Paint()
      ..color = color.withOpacity(.55)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(0, baseline)
      ..lineTo(size.width, baseline);
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant TrafficSparklinePainter oldDelegate) => oldDelegate.color != color;
}
