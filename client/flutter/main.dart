import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:file_picker/file_picker.dart';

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
  bool connected = false, persian = false;
  String selectedProfile = 'Clifton-Germany.yaml';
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

  Future<void> importProfile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['yaml', 'yml', 'conf', 'json', 'txt'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (!mounted) return;
      showPlusVpnMessage(tr('Could not read selected file','خواندن فایل انتخاب‌شده ممکن نشد'));
      return;
    }
    // Import UI currently stores the selected filename; protocol parsing and tunnel
    // activation are intentionally deferred until supported parsers are integrated.
    setState(() => selectedProfile = file.name);
    if (!mounted) return;
    showPlusVpnMessage(tr('Profile file selected','فایل پروفایل انتخاب شد'));
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(18), children: [
      Align(alignment: Alignment.topRight, child: TextButton(onPressed: () => setState(() => persian = !persian), child: Text(persian ? 'English' : 'فارسی'))),
      panel(SizedBox(height: 245, child: Stack(clipBehavior: Clip.none, children: [
        Positioned(top: 18, left: 12, right: 12, child: Row(children: [
          const Expanded(child: Text('2.147.162.191', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
          pill(tr('Home','خانه')), const SizedBox(width: 8), pill(tr(connected ? 'Connected' : 'Good', connected ? 'متصل' : 'خوب'), color: const Color(0xFF16A765)),
        ])),
        Positioned(left: 30, top: 100, child: Opacity(opacity: .43, child: const CanadaFlag())),
        Positioned(left: 30, top: 195, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Run time','زمان اجرا')), const Text('—', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
        ])),
        Positioned(right: 20, top: 64, child: Column(children: [
          Container(width: 140, height: 140, decoration: BoxDecoration(shape: BoxShape.circle, color: connected ? const Color(0xFF16A765) : const Color(0xFF526DDB), boxShadow: [BoxShadow(color: const Color(0xFF526DDB).withOpacity(.18), blurRadius: 0, spreadRadius: 10)]),
            child: Material(color: Colors.transparent, child: InkWell(customBorder: const CircleBorder(), onTap: () => setState(() => connected = !connected), child: const Icon(Icons.power_settings_new, color: Colors.white, size: 48)))),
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
        Text(selectedProfile, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)), Text(tr('Selected profile file','فایل پروفایل انتخاب‌شده')),
        TextButton.icon(onPressed: importProfile, icon: const Icon(Icons.file_open), label: Text(tr('Import profile','وارد کردن پروفایل'))),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [count('1', tr('Groups','گروه‌ها')), count('1', tr('Proxies','پروکسی‌ها')), count('8', tr('Rules','قوانین'))]),
      ])),
      const SizedBox(height: 14),
      panel(Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [nav(Icons.dashboard, tr('Dashboard','داشبورد'), true), nav(Icons.language, tr('Proxies','پروکسی‌ها'), false), nav(Icons.description, tr('Profiles','پروفایل‌ها'), false), nav(Icons.work, tr('Tools','ابزارها'), false)])),
    ]))),
  );

  Widget panel(Widget child) => Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30), boxShadow: [BoxShadow(color: Colors.black.withOpacity(.05), blurRadius: 18, offset: const Offset(0,7))]), child: child);
  Widget pill(String text, {Color color = const Color(0xFFE9ECFF)}) => Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(24)), child: Text(text));
  Widget heading(IconData icon, String text) => Row(children: [Icon(icon), const SizedBox(width: 10), Text(text, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold))]);
  Widget speedCard(IconData icon, String text, {bool red = false}) => Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, color: red ? Colors.redAccent : Colors.indigo), Text(text), const Text('0 B/s', style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)), const Text('Total 0 B')]));
  Widget mode(String text, IconData icon, bool active) => Expanded(child: Container(margin: const EdgeInsets.symmetric(horizontal: 3), padding: const EdgeInsets.symmetric(vertical: 14), decoration: BoxDecoration(color: active ? const Color(0xFF526DDB) : const Color(0xFFF0F1FC), borderRadius: BorderRadius.circular(24)), child: Column(children: [Icon(icon, color: active ? Colors.white : Colors.indigo), Text(text, style: TextStyle(color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w600))])));
  Widget count(String n, String label) => Column(children: [Text(n, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)), Text(label)]);
  Widget nav(IconData icon, String label, bool active) => Column(children: [Icon(icon, color: active ? const Color(0xFF526DDB) : Colors.blueGrey), Text(label, style: TextStyle(color: active ? const Color(0xFF526DDB) : Colors.blueGrey, fontSize: 12))]);
}

class CanadaFlag extends StatelessWidget {
  const CanadaFlag({super.key});
  @override
  Widget build(BuildContext context) => SizedBox(width: 190, height: 72, child: Row(children: [
    Container(width: 38, color: const Color(0xFFEF5350)), Expanded(child: Container(color: const Color(0xFFFFF8FA), child: const Center(child: Icon(Icons.local_florist, color: Color(0xFFEF5350), size: 43)))), Container(width: 38, color: const Color(0xFFEF5350)),
  ]));
}
