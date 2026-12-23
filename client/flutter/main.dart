import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:yaml/yaml.dart';

void main() => runApp(const PlusVpnApp());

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
  static const MethodChannel _tunnel = MethodChannel('plusvpn/tunnel');
  static const EventChannel _tunnelEvents = EventChannel('plusvpn/tunnel_events');
  StreamSubscription<dynamic>? _tunnelSubscription;
  bool connected = false, persian = false, _tunnelRequestInProgress = false, hasProfile = false;
  int _activeTab = 0;
  final List<Map<String, String>> _runtimeLogs = [];
  void _recordLog(String level, String message) {
    _runtimeLogs.insert(0, {'time': DateTime.now().toIso8601String(), 'level': level, 'message': message});
    if (_runtimeLogs.length > 500) _runtimeLogs.removeLast();
    if (mounted) setState(() {});
  }
  Future<void> _exportLogs() async {
    final textData = _runtimeLogs.map((e) => '${e['time']} [${e['level']}] ${e['message']}').join('\\n');
    try {
      final path = await FilePicker.platform.saveFile(dialogTitle: tr('Export logs', 'ذخیره گزارش‌ها'), fileName: 'plusvpn-logs.txt', type: FileType.custom, allowedExtensions: ['txt'], bytes: Uint8List.fromList(utf8.encode(textData)));
      if (mounted && path != null) showPlusVpnMessage(tr('Logs exported', 'گزارش‌ها ذخیره شدند'));
    } catch (_) { if (mounted) showPlusVpnMessage(tr('Could not export logs', 'ذخیره گزارش‌ها ممکن نشد')); }
  }

  @override
  void initState() {
    super.initState();
    _tunnelSubscription = _tunnelEvents.receiveBroadcastStream().listen(
      _handleTunnelEvent,
      onError: (Object error) {
        _recordLog('ERROR', 'Tunnel event stream failed: $error');
        if (mounted) setState(() => connected = false);
      },
    );
  }

  @override
  void dispose() {
    _tunnelSubscription?.cancel();
    super.dispose();
  }

  void _handleTunnelEvent(dynamic event) {
    bool? next;
    if (event is bool) {
      next = event;
    } else if (event is Map) {
      final value = event['connected'] ?? event['isConnected'];
      if (value is bool) next = value;
    } else if (event is String) {
      if (event.toLowerCase() == 'connected') next = true;
      if (event.toLowerCase() == 'disconnected') next = false;
    }
    if (next != null && mounted) {
      final changed = connected != next;
      setState(() => connected = next!);
      if (changed) _recordLog(next ? 'INFO' : 'WARNING', next ? 'VPN tunnel connected' : 'VPN tunnel disconnected');
    }
  }

  Future<void> _toggleTunnel() async {
    if (!connected && !hasProfile) {
      showPlusVpnMessage(tr('Import a profile before connecting', 'برای اتصال ابتدا یک پروفایل وارد کنید'));
      return;
    }
    if (!connected && _profileFormat != 'conf') {
      showPlusVpnMessage(tr('This engine currently accepts WireGuard .conf profiles only', 'موتور فعلاً فقط پروفایل WireGuard با فرمت conf را می‌پذیرد'));
      return;
    }
    if (_tunnelRequestInProgress) return;
    setState(() => _tunnelRequestInProgress = true);
    _recordLog('INFO', connected ? 'Disconnect requested' : 'Connect requested for $selectedProfile');
    try {
      await _tunnel.invokeMethod<void>(
        connected ? 'disconnect' : 'connect',
        <String, dynamic>{'profile': selectedProfile, 'profileContent': _profileContent},
      );
      // UI state changes only after an authoritative native tunnel event.
    } on PlatformException catch (error) {
      _recordLog('ERROR', 'Tunnel operation failed: ${error.message ?? error.code}');
      if (mounted) {
        showPlusVpnMessage(error.message ?? tr('VPN engine is unavailable', 'موتور اتصال VPN در دسترس نیست'));
      }
    } on MissingPluginException {
      _recordLog('WARNING', 'Native VPN engine plugin is missing');
      if (mounted) {
        showPlusVpnMessage(tr('VPN engine is not installed on this platform yet', 'موتور VPN هنوز برای این پلتفرم نصب نشده است'));
      }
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
    if (format == 'conf') {
      final endpoint = RegExp(r'^\s*Endpoint\s*=\s*(.+)$', multiLine: true).firstMatch(content)?.group(1)?.trim();
      _configurations = endpoint == null
          ? []
          : [{'name': selectedProfile, 'host': endpoint, 'ping': '— ms'}];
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
      showPlusVpnMessage(tr('Profile name updated', 'نام پروفایل تغییر کرد'));
    }
    controller.dispose();
  }

  bool _validateProfile(String content, String format) {
    try {
      if (format == 'conf') {
        final hasInterface = RegExp(r'^\s*\[Interface\]\s*$', multiLine: true).hasMatch(content);
        final hasPeer = RegExp(r'^\s*\[Peer\]\s*$', multiLine: true).hasMatch(content);
        final hasPrivateKey = RegExp(r'^\s*PrivateKey\s*=', multiLine: true).hasMatch(content);
        final hasEndpoint = RegExp(r'^\s*Endpoint\s*=', multiLine: true).hasMatch(content);
        return hasInterface && hasPeer && hasPrivateKey && hasEndpoint;
      }
      final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML or JSON profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML یا JSON وارد کنید'));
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
      setState(() {
        hasProfile = false;
        selectedProfile = tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileContent = null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
      });
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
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
    final extension = _profileFormat == 'json' ? 'json' : _profileFormat == 'conf' ? 'conf' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || fileName == 'No profile selected') {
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
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) => PopupMenuItem<int>(
    value: value,
    child: Row(children: [
      Icon(icon, size: 20, color: destructive ? const Color(0xFFED1844) : null),
      const SizedBox(width: 10),
      Text(tr(en, fa), style: TextStyle(
        color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
      )),
    ]),
  );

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
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }

    final extension = (file.extension ?? '').toLowerCase();
    final format = extension == 'json' ? 'json' : extension == 'conf' ? 'conf' : 'yaml';
    String content;
    try {
      content = utf8.decode(bytes);
    } catch (_) {
      if (!mounted) return;
      showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
      return;
    }
    if (!_validateProfile(content, format)) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Invalid profile: expected YAML/JSON or a WireGuard .conf with Interface and Peer sections', 'پروفایل معتبر نیست؛ YAML/JSON یا فایل WireGuard با بخش‌های Interface و Peer لازم است'));
      return;
    }
    if (!mounted) return;
    setState(() {
      selectedProfile = file.name;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () => setState(() => persian = !persian), child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          const Expanded(child: Text('2.147.162.191', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
          pill(tr('Home','خانه')), const SizedBox(width: 8), pill(tr(connected ? 'Connected' : 'Good', connected ? 'متصل' : 'خوب'), color: const Color(0xFF16A765)),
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
            width: 140, height: 140,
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
              onTap: _tunnelRequestInProgress ? null : _toggleTunnel,
              child: Icon(_tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new, color: Colors.white, size: 48),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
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
          heading(Icons.dns_outlined, tr('Configurations', 'کانفیگ‌ها')),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _selectedConfigurationIndex = i),
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: i == _selectedConfigurationIndex ? const Color(0xFFE9ECFF) : const Color(0xFFF7F8FD),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: i == _selectedConfigurationIndex ? const Color(0xFF526DDB) : Colors.transparent),
                ),
                child: Row(children: [
                  CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 42, height: 27),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (i == _selectedConfigurationIndex)
                    const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 19),
                ]),
              ),
            ),
        ])),
      ],

      ] else if (_activeTab == 1) ...[
        _proxiesTab(),
      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else ...[
        _toolsTab(),
      ],
      const SizedBox(height: 14),
      panel(Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
        nav(Icons.language, tr('Proxies','پروکسی‌ها'), 1),
        nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
        nav(Icons.work, tr('Tools','ابزارها'), 3),
      ])),
    ]))),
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
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 48),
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
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.add),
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
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
      ])),
    ],
  ]);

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
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), () => _showToolDetails('DNS', 'DNS', 'DNS configuration covers enablement, listen address, upstream/fallback servers, fake-IP ranges and DNS routing rules. Engine-backed application is pending.', 'تنظیمات DNS شامل فعال‌سازی، آدرس شنود، سرورهای اصلی و جایگزین، محدوده Fake-IP و قوانین مسیریابی DNS است. اعمال تنظیمات به موتور نیاز دارد.')),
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
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () => setState(() => persian = !persian), trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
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
  Widget speedCard(IconData icon, String text, {bool red = false}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      const Text('0 B/s', style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      const Text('Total 0 B', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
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
    return Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _activeTab = index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: active ? const Color(0xFF526DDB) : Colors.blueGrey),
          const SizedBox(height: 3),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: active ? const Color(0xFF526DDB) : Colors.blueGrey,
              fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
        ]),
      ),
    ));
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
, multiLine: true).hasMatch(content);
        final hasPeer = RegExp(r'^\\s*\\[Peer\\]\\s*
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML or JSON profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML یا JSON وارد کنید'));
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
      setState(() {
        hasProfile = false;
        selectedProfile = tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileContent = null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
      });
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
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
    final extension = _profileFormat == 'json' ? 'json' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || fileName == 'No profile selected') {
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
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) => PopupMenuItem<int>(
    value: value,
    child: Row(children: [
      Icon(icon, size: 20, color: destructive ? const Color(0xFFED1844) : null),
      const SizedBox(width: 10),
      Text(tr(en, fa), style: TextStyle(
        color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
      )),
    ]),
  );

  Future<void> importProfile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }

    final extension = (file.extension ?? '').toLowerCase();
    final format = extension == 'json' ? 'json' : 'yaml';
    String content;
    try {
      content = utf8.decode(bytes);
    } catch (_) {
      if (!mounted) return;
      showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
      return;
    }
    if (!_validateProfile(content, format)) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Invalid YAML/JSON profile structure', 'ساختار فایل YAML/JSON معتبر نیست'));
      return;
    }
    if (!mounted) return;
    setState(() {
      selectedProfile = file.name;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () => setState(() => persian = !persian), child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          const Expanded(child: Text('2.147.162.191', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
          pill(tr('Home','خانه')), const SizedBox(width: 8), pill(tr(connected ? 'Connected' : 'Good', connected ? 'متصل' : 'خوب'), color: const Color(0xFF16A765)),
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
            width: 140, height: 140,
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
              onTap: _tunnelRequestInProgress ? null : _toggleTunnel,
              child: Icon(_tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new, color: Colors.white, size: 48),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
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
          heading(Icons.dns_outlined, tr('Configurations', 'کانفیگ‌ها')),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _selectedConfigurationIndex = i),
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: i == _selectedConfigurationIndex ? const Color(0xFFE9ECFF) : const Color(0xFFF7F8FD),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: i == _selectedConfigurationIndex ? const Color(0xFF526DDB) : Colors.transparent),
                ),
                child: Row(children: [
                  CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 42, height: 27),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (i == _selectedConfigurationIndex)
                    const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 19),
                ]),
              ),
            ),
        ])),
      ],

      ] else if (_activeTab == 1) ...[
        _proxiesTab(),
      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else ...[
        _toolsTab(),
      ],
      const SizedBox(height: 14),
      panel(Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
        nav(Icons.language, tr('Proxies','پروکسی‌ها'), 1),
        nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
        nav(Icons.work, tr('Tools','ابزارها'), 3),
      ])),
    ]))),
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
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 48),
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
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.add),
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
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
      ])),
    ],
  ]);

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
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), () => _showToolDetails('DNS', 'DNS', 'DNS configuration covers enablement, listen address, upstream/fallback servers, fake-IP ranges and DNS routing rules. Engine-backed application is pending.', 'تنظیمات DNS شامل فعال‌سازی، آدرس شنود، سرورهای اصلی و جایگزین، محدوده Fake-IP و قوانین مسیریابی DNS است. اعمال تنظیمات به موتور نیاز دارد.')),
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
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () => setState(() => persian = !persian), trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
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
  Widget speedCard(IconData icon, String text, {bool red = false}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      const Text('0 B/s', style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      const Text('Total 0 B', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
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
    return Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _activeTab = index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: active ? const Color(0xFF526DDB) : Colors.blueGrey),
          const SizedBox(height: 3),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: active ? const Color(0xFF526DDB) : Colors.blueGrey,
              fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
        ]),
      ),
    ));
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
, multiLine: true).hasMatch(content);
        return hasInterface && hasPeer && content.contains('PrivateKey') && content.contains('Endpoint');
      }
      final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML or JSON profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML یا JSON وارد کنید'));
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
      setState(() {
        hasProfile = false;
        selectedProfile = tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileContent = null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
      });
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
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
    final extension = _profileFormat == 'json' ? 'json' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || fileName == 'No profile selected') {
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
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) => PopupMenuItem<int>(
    value: value,
    child: Row(children: [
      Icon(icon, size: 20, color: destructive ? const Color(0xFFED1844) : null),
      const SizedBox(width: 10),
      Text(tr(en, fa), style: TextStyle(
        color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
      )),
    ]),
  );

  Future<void> importProfile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }

    final extension = (file.extension ?? '').toLowerCase();
    final format = extension == 'json' ? 'json' : 'yaml';
    String content;
    try {
      content = utf8.decode(bytes);
    } catch (_) {
      if (!mounted) return;
      showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
      return;
    }
    if (!_validateProfile(content, format)) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Invalid YAML/JSON profile structure', 'ساختار فایل YAML/JSON معتبر نیست'));
      return;
    }
    if (!mounted) return;
    setState(() {
      selectedProfile = file.name;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () => setState(() => persian = !persian), child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          const Expanded(child: Text('2.147.162.191', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
          pill(tr('Home','خانه')), const SizedBox(width: 8), pill(tr(connected ? 'Connected' : 'Good', connected ? 'متصل' : 'خوب'), color: const Color(0xFF16A765)),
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
            width: 140, height: 140,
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
              onTap: _tunnelRequestInProgress ? null : _toggleTunnel,
              child: Icon(_tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new, color: Colors.white, size: 48),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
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
          heading(Icons.dns_outlined, tr('Configurations', 'کانفیگ‌ها')),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _selectedConfigurationIndex = i),
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: i == _selectedConfigurationIndex ? const Color(0xFFE9ECFF) : const Color(0xFFF7F8FD),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: i == _selectedConfigurationIndex ? const Color(0xFF526DDB) : Colors.transparent),
                ),
                child: Row(children: [
                  CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 42, height: 27),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (i == _selectedConfigurationIndex)
                    const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 19),
                ]),
              ),
            ),
        ])),
      ],

      ] else if (_activeTab == 1) ...[
        _proxiesTab(),
      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else ...[
        _toolsTab(),
      ],
      const SizedBox(height: 14),
      panel(Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
        nav(Icons.language, tr('Proxies','پروکسی‌ها'), 1),
        nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
        nav(Icons.work, tr('Tools','ابزارها'), 3),
      ])),
    ]))),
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
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 48),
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
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.add),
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
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
      ])),
    ],
  ]);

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
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), () => _showToolDetails('DNS', 'DNS', 'DNS configuration covers enablement, listen address, upstream/fallback servers, fake-IP ranges and DNS routing rules. Engine-backed application is pending.', 'تنظیمات DNS شامل فعال‌سازی، آدرس شنود، سرورهای اصلی و جایگزین، محدوده Fake-IP و قوانین مسیریابی DNS است. اعمال تنظیمات به موتور نیاز دارد.')),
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
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () => setState(() => persian = !persian), trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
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
  Widget speedCard(IconData icon, String text, {bool red = false}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      const Text('0 B/s', style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      const Text('Total 0 B', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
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
    return Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _activeTab = index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: active ? const Color(0xFF526DDB) : Colors.blueGrey),
          const SizedBox(height: 3),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: active ? const Color(0xFF526DDB) : Colors.blueGrey,
              fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
        ]),
      ),
    ));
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
, multiLine: true).firstMatch(content)?.group(1)?.trim();
      _configurations = endpoint == null ? [] : [{'name': selectedProfile, 'host': endpoint, 'ping': '— ms'}];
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
      showPlusVpnMessage(tr('Profile name updated', 'نام پروفایل تغییر کرد'));
    }
    controller.dispose();
  }

  bool _validateProfile(String content, String format) {
    try {
      if (format == 'conf') {
        final hasInterface = RegExp(r'^\\s*\\[Interface\\]\\s*
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML or JSON profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML یا JSON وارد کنید'));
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
      setState(() {
        hasProfile = false;
        selectedProfile = tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileContent = null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
      });
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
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
    final extension = _profileFormat == 'json' ? 'json' : _profileFormat == 'conf' ? 'conf' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || fileName == 'No profile selected') {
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
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) => PopupMenuItem<int>(
    value: value,
    child: Row(children: [
      Icon(icon, size: 20, color: destructive ? const Color(0xFFED1844) : null),
      const SizedBox(width: 10),
      Text(tr(en, fa), style: TextStyle(
        color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
      )),
    ]),
  );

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
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }

    final extension = (file.extension ?? '').toLowerCase();
    final format = extension == 'json' ? 'json' : extension == 'conf' ? 'conf' : 'yaml';
    String content;
    try {
      content = utf8.decode(bytes);
    } catch (_) {
      if (!mounted) return;
      showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
      return;
    }
    if (!_validateProfile(content, format)) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Invalid profile: expected YAML/JSON or a WireGuard .conf with Interface and Peer sections', 'پروفایل معتبر نیست؛ YAML/JSON یا فایل WireGuard با بخش‌های Interface و Peer لازم است'));
      return;
    }
    if (!mounted) return;
    setState(() {
      selectedProfile = file.name;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () => setState(() => persian = !persian), child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          const Expanded(child: Text('2.147.162.191', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
          pill(tr('Home','خانه')), const SizedBox(width: 8), pill(tr(connected ? 'Connected' : 'Good', connected ? 'متصل' : 'خوب'), color: const Color(0xFF16A765)),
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
            width: 140, height: 140,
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
              onTap: _tunnelRequestInProgress ? null : _toggleTunnel,
              child: Icon(_tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new, color: Colors.white, size: 48),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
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
          heading(Icons.dns_outlined, tr('Configurations', 'کانفیگ‌ها')),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _selectedConfigurationIndex = i),
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: i == _selectedConfigurationIndex ? const Color(0xFFE9ECFF) : const Color(0xFFF7F8FD),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: i == _selectedConfigurationIndex ? const Color(0xFF526DDB) : Colors.transparent),
                ),
                child: Row(children: [
                  CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 42, height: 27),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (i == _selectedConfigurationIndex)
                    const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 19),
                ]),
              ),
            ),
        ])),
      ],

      ] else if (_activeTab == 1) ...[
        _proxiesTab(),
      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else ...[
        _toolsTab(),
      ],
      const SizedBox(height: 14),
      panel(Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
        nav(Icons.language, tr('Proxies','پروکسی‌ها'), 1),
        nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
        nav(Icons.work, tr('Tools','ابزارها'), 3),
      ])),
    ]))),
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
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 48),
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
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.add),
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
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
      ])),
    ],
  ]);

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
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), () => _showToolDetails('DNS', 'DNS', 'DNS configuration covers enablement, listen address, upstream/fallback servers, fake-IP ranges and DNS routing rules. Engine-backed application is pending.', 'تنظیمات DNS شامل فعال‌سازی، آدرس شنود، سرورهای اصلی و جایگزین، محدوده Fake-IP و قوانین مسیریابی DNS است. اعمال تنظیمات به موتور نیاز دارد.')),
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
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () => setState(() => persian = !persian), trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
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
  Widget speedCard(IconData icon, String text, {bool red = false}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      const Text('0 B/s', style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      const Text('Total 0 B', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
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
    return Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _activeTab = index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: active ? const Color(0xFF526DDB) : Colors.blueGrey),
          const SizedBox(height: 3),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: active ? const Color(0xFF526DDB) : Colors.blueGrey,
              fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
        ]),
      ),
    ));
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
, multiLine: true).hasMatch(content);
        final hasPeer = RegExp(r'^\\s*\\[Peer\\]\\s*
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML or JSON profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML یا JSON وارد کنید'));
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
      setState(() {
        hasProfile = false;
        selectedProfile = tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileContent = null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
      });
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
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
    final extension = _profileFormat == 'json' ? 'json' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || fileName == 'No profile selected') {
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
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) => PopupMenuItem<int>(
    value: value,
    child: Row(children: [
      Icon(icon, size: 20, color: destructive ? const Color(0xFFED1844) : null),
      const SizedBox(width: 10),
      Text(tr(en, fa), style: TextStyle(
        color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
      )),
    ]),
  );

  Future<void> importProfile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }

    final extension = (file.extension ?? '').toLowerCase();
    final format = extension == 'json' ? 'json' : 'yaml';
    String content;
    try {
      content = utf8.decode(bytes);
    } catch (_) {
      if (!mounted) return;
      showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
      return;
    }
    if (!_validateProfile(content, format)) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Invalid YAML/JSON profile structure', 'ساختار فایل YAML/JSON معتبر نیست'));
      return;
    }
    if (!mounted) return;
    setState(() {
      selectedProfile = file.name;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () => setState(() => persian = !persian), child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          const Expanded(child: Text('2.147.162.191', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
          pill(tr('Home','خانه')), const SizedBox(width: 8), pill(tr(connected ? 'Connected' : 'Good', connected ? 'متصل' : 'خوب'), color: const Color(0xFF16A765)),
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
            width: 140, height: 140,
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
              onTap: _tunnelRequestInProgress ? null : _toggleTunnel,
              child: Icon(_tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new, color: Colors.white, size: 48),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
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
          heading(Icons.dns_outlined, tr('Configurations', 'کانفیگ‌ها')),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _selectedConfigurationIndex = i),
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: i == _selectedConfigurationIndex ? const Color(0xFFE9ECFF) : const Color(0xFFF7F8FD),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: i == _selectedConfigurationIndex ? const Color(0xFF526DDB) : Colors.transparent),
                ),
                child: Row(children: [
                  CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 42, height: 27),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (i == _selectedConfigurationIndex)
                    const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 19),
                ]),
              ),
            ),
        ])),
      ],

      ] else if (_activeTab == 1) ...[
        _proxiesTab(),
      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else ...[
        _toolsTab(),
      ],
      const SizedBox(height: 14),
      panel(Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
        nav(Icons.language, tr('Proxies','پروکسی‌ها'), 1),
        nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
        nav(Icons.work, tr('Tools','ابزارها'), 3),
      ])),
    ]))),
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
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 48),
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
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.add),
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
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
      ])),
    ],
  ]);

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
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), () => _showToolDetails('DNS', 'DNS', 'DNS configuration covers enablement, listen address, upstream/fallback servers, fake-IP ranges and DNS routing rules. Engine-backed application is pending.', 'تنظیمات DNS شامل فعال‌سازی، آدرس شنود، سرورهای اصلی و جایگزین، محدوده Fake-IP و قوانین مسیریابی DNS است. اعمال تنظیمات به موتور نیاز دارد.')),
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
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () => setState(() => persian = !persian), trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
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
  Widget speedCard(IconData icon, String text, {bool red = false}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      const Text('0 B/s', style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      const Text('Total 0 B', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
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
    return Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _activeTab = index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: active ? const Color(0xFF526DDB) : Colors.blueGrey),
          const SizedBox(height: 3),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: active ? const Color(0xFF526DDB) : Colors.blueGrey,
              fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
        ]),
      ),
    ));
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
, multiLine: true).hasMatch(content);
        return hasInterface && hasPeer && content.contains('PrivateKey') && content.contains('Endpoint');
      }
      final dynamic decoded = format == 'json' ? jsonDecode(content) : loadYaml(content);
      return decoded is Map || decoded is List;
    } catch (_) {
      return false;
    }
  }

  Future<void> _editProfile() async {
    if (!hasProfile || _profileContent == null) {
      showPlusVpnMessage(tr('Import a YAML or JSON profile to edit it', 'برای ویرایش، ابتدا پروفایل YAML یا JSON وارد کنید'));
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
      setState(() {
        hasProfile = false;
        selectedProfile = tr('No profile selected', 'پروفایلی انتخاب نشده');
        _profileContent = null;
        _configurations = [];
        _selectedConfigurationIndex = 0;
      });
      showPlusVpnMessage(tr('Profile removed from the current view', 'پروفایل از فهرست فعلی حذف شد'));
    }
  }

  String? _subscriptionLink() {
    final content = _profileContent;
    if (!hasProfile || content == null) return null;
    try {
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
    final extension = _profileFormat == 'json' ? 'json' : 'yaml';
    var fileName = selectedProfile.trim();
    if (fileName.isEmpty || fileName == 'No profile selected') {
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
      _profileMenuItem(9, Icons.delete_outline, 'حذف', 'Delete', destructive: true),
    ],
    icon: const Icon(Icons.more_vert),
  );

  PopupMenuItem<int> _profileMenuItem(
    int value, IconData icon, String fa, String en, {bool destructive = false}
  ) => PopupMenuItem<int>(
    value: value,
    child: Row(children: [
      Icon(icon, size: 20, color: destructive ? const Color(0xFFED1844) : null),
      const SizedBox(width: 10),
      Text(tr(en, fa), style: TextStyle(
        color: destructive ? const Color(0xFFED1844) : null,
        fontWeight: destructive ? FontWeight.w600 : FontWeight.normal,
      )),
    ]),
  );

  Future<void> importProfile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not read selected file', 'خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }

    final extension = (file.extension ?? '').toLowerCase();
    final format = extension == 'json' ? 'json' : 'yaml';
    String content;
    try {
      content = utf8.decode(bytes);
    } catch (_) {
      if (!mounted) return;
      showPlusVpnMessage(tr('The selected file is not valid UTF-8 text', 'فایل انتخاب‌شده متن UTF-8 معتبر نیست'));
      return;
    }
    if (!_validateProfile(content, format)) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Invalid YAML/JSON profile structure', 'ساختار فایل YAML/JSON معتبر نیست'));
      return;
    }
    if (!mounted) return;
    setState(() {
      selectedProfile = file.name;
      hasProfile = true;
      _profileContent = content;
      _profileFormat = format;
      _refreshConfigurations(content, format);
    });
    showPlusVpnMessage(tr('Profile imported and syntax checked', 'پروفایل وارد و ساختار آن بررسی شد'));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      if (_activeTab == 0) ...[
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () => setState(() => persian = !persian), child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          const Expanded(child: Text('2.147.162.191', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
          pill(tr('Home','خانه')), const SizedBox(width: 8), pill(tr(connected ? 'Connected' : 'Good', connected ? 'متصل' : 'خوب'), color: const Color(0xFF16A765)),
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
            width: 140, height: 140,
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
              onTap: _tunnelRequestInProgress ? null : _toggleTunnel,
              child: Icon(_tunnelRequestInProgress ? Icons.more_horiz : Icons.power_settings_new, color: Colors.white, size: 48),
            )),
          ),
          const SizedBox(height: 8), Text(tr('Organization','سازمان‌دهنده'), style: const TextStyle(fontWeight: FontWeight.w600)), const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
        ])),
      ]))),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.speed, tr('Network speed','سرعت شبکه')), const SizedBox(height: 14),
        Row(children: [Expanded(child: speedCard(Icons.arrow_upward, tr('Upload','آپلود'))), const SizedBox(width: 12), Expanded(child: speedCard(Icons.arrow_downward, tr('Download','دانلود'), red: true))]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.alt_route, tr('Outbound','اتصال خروجی')), const SizedBox(height: 14),
        Row(children: [mode(tr('Rule','قوانین'), Icons.list_alt, true), mode(tr('Global','جهانی'), Icons.language, false), mode(tr('Direct','مستقیم'), Icons.adjust, false)]),
      ])),
      const SizedBox(height: 16),
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading(Icons.description_outlined, tr('Profile','پروفایل')), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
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
          heading(Icons.dns_outlined, tr('Configurations', 'کانفیگ‌ها')),
          const SizedBox(height: 10),
          for (var i = 0; i < _configurations.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _selectedConfigurationIndex = i),
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: BoxDecoration(
                  color: i == _selectedConfigurationIndex ? const Color(0xFFE9ECFF) : const Color(0xFFF7F8FD),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: i == _selectedConfigurationIndex ? const Color(0xFF526DDB) : Colors.transparent),
                ),
                child: Row(children: [
                  CountryFlag(emoji: _flagEmoji(_configurations[i]['country']), width: 42, height: 27),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_configurations[i]['name']!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (i == _selectedConfigurationIndex)
                    const Icon(Icons.check_circle, color: Color(0xFF526DDB), size: 19),
                ]),
              ),
            ),
        ])),
      ],

      ] else if (_activeTab == 1) ...[
        _proxiesTab(),
      ] else if (_activeTab == 2) ...[
        _profilesTab(),
      ] else ...[
        _toolsTab(),
      ],
      const SizedBox(height: 14),
      panel(Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        nav(Icons.dashboard, tr('Dashboard','داشبورد'), 0),
        nav(Icons.language, tr('Proxies','پروکسی‌ها'), 1),
        nav(Icons.description, tr('Profiles','پروفایل‌ها'), 2),
        nav(Icons.work, tr('Tools','ابزارها'), 3),
      ])),
    ]))),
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
                        padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 48),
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
    _sectionHeader(Icons.description_outlined, tr('Profiles', 'پروفایل‌ها'),
      tr('Manage imported connection profiles', 'مدیریت پروفایل‌های اتصال واردشده')),
    const SizedBox(height: 18),
    if (!hasProfile)
      _emptyState(Icons.folder_open_outlined, tr('No profile imported','پروفایلی وارد نشده'),
        tr('Add a YAML or JSON profile to manage its configurations.', 'برای مدیریت کانفیگ‌ها یک پروفایل YAML یا JSON اضافه کنید.'),
        action: FilledButton.icon(onPressed: importProfile, icon: const Icon(Icons.add),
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
      panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        heading(Icons.tune, tr('Profile actions','عملیات پروفایل')),
        const SizedBox(height: 8),
        _actionRow(Icons.drive_file_rename_outline, tr('Rename profile','تغییر نام پروفایل'), _renameProfile),
        _actionRow(Icons.delete_outline, tr('Remove profile','حذف پروفایل'), _deleteProfile, destructive: true),
      ])),
    ],
  ]);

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
      _toolTile(Icons.dns, tr('DNS', 'DNS'), tr('DNS mode, servers, fake-IP and rules', 'حالت DNS، سرورها، Fake-IP و قوانین'), () => _showToolDetails('DNS', 'DNS', 'DNS configuration covers enablement, listen address, upstream/fallback servers, fake-IP ranges and DNS routing rules. Engine-backed application is pending.', 'تنظیمات DNS شامل فعال‌سازی، آدرس شنود، سرورهای اصلی و جایگزین، محدوده Fake-IP و قوانین مسیریابی DNS است. اعمال تنظیمات به موتور نیاز دارد.')),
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
      _toolTile(Icons.translate, tr('Language', 'زبان'), tr('Persian / English', 'فارسی / انگلیسی'), () => setState(() => persian = !persian), trailing: Text(persian ? 'FA' : 'EN', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF526DDB)))),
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
  Widget speedCard(IconData icon, String text, {bool red = false}) => Container(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: red ? const Color(0xFFED1844) : const Color(0xFF526DDB), size: 20),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
      const SizedBox(height: 8),
      const Text('0 B/s', style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)),
      const Text('Total 0 B', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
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
    return Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _activeTab = index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: active ? const Color(0xFF526DDB) : Colors.blueGrey),
          const SizedBox(height: 3),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: active ? const Color(0xFF526DDB) : Colors.blueGrey,
              fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
        ]),
      ),
    ));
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
