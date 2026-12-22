import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

void main() => runApp(const PlusVpnApp());

class PlusVpnApp extends StatelessWidget {
  const PlusVpnApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'PlusVPN',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF526DDB)),
          scaffoldBackgroundColor: const Color(0xFFF3F5FF),
          fontFamily: 'Roboto',
        ),
        supportedLocales: const [Locale('en'), Locale('fa')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const DashboardScreen(),
      );
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool connected = false;
  bool persian = false;
  String t(String en, String fa) => persian ? fa : en;

  @override
  Widget build(BuildContext context) {
    final textDir = persian ? TextDirection.rtl : TextDirection.ltr;
    return Directionality(
      textDirection: textDir,
      child: Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Align(
                alignment: Alignment.topRight,
                child: TextButton(
                  onPressed: () => setState(() => persian = !persian),
                  child: Text(persian ? 'English' : 'فارسی'),
                ),
              ),
              _panel(
                child: SizedBox(
                  height: 245,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(top: 18, left: 12, right: 12,
                        child: Row(children: [
                          Expanded(child: Text('2.147.162.191',
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
                          _pill(t('Home','خانه')),
                          const SizedBox(width: 8),
                          _pill(t(connected ? 'Connected' : 'Good', connected ? 'متصل' : 'خوب'),
                            color: connected ? const Color(0xFF16A765) : const Color(0xFF16A765)),
                        ]),
                      ),
                      Positioned(left: 30, top: 76,
                        child: Opacity(opacity: .42,
                          child: const Text('🇨🇦', style: TextStyle(fontSize: 110)))),
                      Positioned(left: 30, top: 195,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(t('Run time','زمان اجرا')),
                          const Text('—', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
                        ])),
                      Positioned(right: 20, top: 64,
                        child: Column(children: [
                          Material(
                            color: connected ? const Color(0xFF16A765) : const Color(0xFF526DDB),
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => setState(() => connected = !connected),
                              child: const SizedBox(width: 126, height: 126,
                                child: Icon(Icons.power_settings_new, color: Colors.white, size: 44)),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(t('Organization','سازمان‌دهنده'),
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                          const Text('PlusVPN', style: TextStyle(fontWeight: FontWeight.bold)),
                        ]),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _heading(Icons.speed, t('Network speed','سرعت شبکه')),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: _speedCard(Icons.arrow_upward, t('Upload','آپلود'))),
                  const SizedBox(width: 12),
                  Expanded(child: _speedCard(Icons.arrow_downward, t('Download','دانلود'), red: true)),
                ]),
              ])),
              const SizedBox(height: 16),
              _panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _heading(Icons.alt_route, t('Outbound','اتصال خروجی')),
                const SizedBox(height: 14),
                Row(children: [
                  _mode(t('Rule','قوانین'), Icons.list_alt, true),
                  _mode(t('Global','جهانی'), Icons.language, false),
                  _mode(t('Direct','مستقیم'), Icons.adjust, false),
                ]),
              ])),
              const SizedBox(height: 16),
              _panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _heading(Icons.description_outlined, t('Profile','پروفایل')),
                const SizedBox(height: 14),
                const Text('Clifton-Germany.yaml', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                Text(t('Updated 12 hours ago','بروزرسانی شده ۱۲ ساعت قبل')),
                const SizedBox(height: 20),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  _count('1', t('Groups','گروه‌ها')),
                  _count('1', t('Proxies','پروکسی‌ها')),
                  _count('8', t('Rules','قوانین')),
                ]),
              ])),
              const SizedBox(height: 14),
              _panel(child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                _nav(Icons.dashboard, t('Dashboard','داشبورد'), true),
                _nav(Icons.language, t('Proxies','پروکسی‌ها'), false),
                _nav(Icons.description, t('Profiles','پروفایل‌ها'), false),
                _nav(Icons.work, t('Tools','ابزارها'), false),
              ])),
            ],
          ),
        ),
      ),
    );
  }

  Widget _panel({required Widget child}) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30),
      boxShadow: [BoxShadow(color: Colors.black.withOpacity(.05), blurRadius: 18, offset: const Offset(0, 7))]),
    child: child,
  );
  Widget _pill(String label, {Color color = const Color(0xFFE9ECFF)}) =>
    Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(24)), child: Text(label));
  Widget _heading(IconData icon, String label) => Row(children: [Icon(icon), const SizedBox(width: 10),
    Text(label, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold))]);
  Widget _speedCard(IconData icon, String label, {bool red = false}) => Expanded(
    child: Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: const Color(0xFFF0F1FC),
      borderRadius: BorderRadius.circular(24)), child: Column(crossAxisAlignment: CrossAxisAlignment.start,
      children: [Icon(icon, color: red ? Colors.redAccent : Colors.indigo), Text(label),
        const Text('0 B/s', style: TextStyle(fontSize: 27, fontWeight: FontWeight.bold)), const Text('Total 0 B')]))));
  Widget _mode(String label, IconData icon, bool active) => Expanded(
    child: Container(margin: const EdgeInsets.symmetric(horizontal: 3), padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(color: active ? const Color(0xFF526DDB) : const Color(0xFFF0F1FC),
        borderRadius: BorderRadius.circular(24)), child: Column(children: [
          Icon(icon, color: active ? Colors.white : Colors.indigo),
          Text(label, style: TextStyle(color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w600)),
        ])));
  Widget _count(String n, String label) => Column(children: [Text(n, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)), Text(label)]);
  Widget _nav(IconData icon, String label, bool active) => Column(children: [
    Icon(icon, color: active ? const Color(0xFF526DDB) : Colors.blueGrey),
    Text(label, style: TextStyle(color: active ? const Color(0xFF526DDB) : Colors.blueGrey, fontSize: 12)),
  ]);
}
