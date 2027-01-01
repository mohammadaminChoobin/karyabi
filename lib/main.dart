import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const supabaseUrl = 'https://uxgnbyxdmpdfqdxfygei.supabase.co';
const supabaseKey = 'sb_publishable_D3eJkeNz2lZ2OokXypNhTw_y2rrjbSH';
const trustLabels = {1: 'بررسی‌نشده', 2: 'مطمئن', 3: 'بسیار مطمئن'};
const trustColors = {1: Colors.grey, 2: Colors.teal, 3: Colors.orange};
const categories = ['رستوران', 'ساختمان', 'تولیدی', 'فروشگاه', 'خدمات', 'حمل‌ونقل', 'اداری', 'سایر'];

late SharedPreferences prefs;
final themeMode = ValueNotifier(ThemeMode.system);

class Api {
  static String? token;
  static Map? user;
  static bool admin = false;
  static Set<int> favs = {};

  static Future<dynamic> send(String method, String path, [Object? body, bool retry = true]) async {
    final req = http.Request(method, Uri.parse('$supabaseUrl$path'));
    req.headers.addAll({
      'apikey': supabaseKey,
      'Content-Type': 'application/json',
      'Prefer': 'return=representation',
      if (token != null) 'Authorization': 'Bearer $token',
    });
    if (body != null) req.body = jsonEncode(body);
    final r = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 20)));
    if (r.statusCode == 401 && token != null && retry && await refresh()) {
      return send(method, path, body, false);
    }
    final data = r.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode >= 300) {
      final msg = data is Map ? (data['msg'] ?? data['message'] ?? data['error_description']) : null;
      throw '${msg ?? 'خطای سرور (${r.statusCode})'}';
    }
    return data;
  }

  static Future<void> _session(Map d) async {
    token = d['access_token'];
    user = d['user'];
    await prefs.setString('refresh', d['refresh_token']);
    admin = await send('POST', '/rest/v1/rpc/is_admin', {}) == true;
    final List f = await send('GET', '/rest/v1/favorites?select=job_id');
    favs = {for (final x in f) x['job_id'] as int};
  }

  static Future<bool> refresh() async {
    final saved = prefs.getString('refresh');
    if (saved == null) return false;
    token = null;
    try {
      await _session(await send('POST', '/auth/v1/token?grant_type=refresh_token', {'refresh_token': saved}));
      return true;
    } on String {
      await logout();
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> signIn(String email, String password) async =>
      _session(await send('POST', '/auth/v1/token?grant_type=password', {'email': email, 'password': password}));

  static Future<void> signUp(String name, String email, String password) async {
    final d = await send('POST', '/auth/v1/signup', {'email': email, 'password': password, 'data': {'name': name}});
    if (d['access_token'] == null) throw 'ایمیل خود را تأیید کنید';
    await _session(d);
  }

  static Future<void> logout() async {
    token = null;
    user = null;
    admin = false;
    favs = {};
    await prefs.remove('refresh');
  }

  static Future<List> jobs() async => await send('GET', '/rest/v1/jobs?select=*&order=created_at.desc');

  static Future<void> save(Map data, int? id) async {
    final List rows = id == null
        ? await send('POST', '/rest/v1/jobs', data)
        : await send('PATCH', '/rest/v1/jobs?id=eq.$id', data);
    if (rows.isEmpty) throw 'اجازه این کار را ندارید';
  }

  static Future<void> delete(int id) async {
    final List rows = await send('DELETE', '/rest/v1/jobs?id=eq.$id');
    if (rows.isEmpty) throw 'اجازه این کار را ندارید';
  }

  static Future<void> toggleFav(int id) async {
    if (favs.contains(id)) {
      await send('DELETE', '/rest/v1/favorites?job_id=eq.$id');
      favs.remove(id);
    } else {
      await send('POST', '/rest/v1/favorites', {'job_id': id});
      favs.add(id);
    }
  }
}

void toast(BuildContext c, Object e) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text('$e')));

String latin(String s) => s.replaceAllMapped(RegExp('[۰-۹٠-٩]'), (m) {
      final c = m[0]!.codeUnitAt(0);
      return '${c >= 0x06F0 ? c - 0x06F0 : c - 0x0660}';
    });

String money(int n) => '$n'.replaceAll(RegExp(r'\B(?=(\d{3})+$)'), ',');

String salaryText(Map j) {
  final int? a = j['salary_min'], b = j['salary_max'];
  if (a != null && b != null) return '${money(a)} تا ${money(b)} لیر';
  if (a != null) return 'از ${money(a)} لیر';
  if (b != null) return 'تا ${money(b)} لیر';
  return (j['salary'] ?? '') == '' ? 'توافقی' : j['salary'];
}

String hoursText(Map j) => j['work_from'] != '' && j['work_to'] != ''
    ? '${j['work_from']} تا ${j['work_to']}'
    : ((j['hours'] ?? '') == '' ? 'توافقی' : j['hours']);

Future<void> openUri(BuildContext c, Uri u) async {
  try {
    if (!await launchUrl(u, mode: LaunchMode.externalApplication)) throw 'x';
  } catch (_) {
    if (c.mounted) toast(c, 'باز نشد');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  prefs = await SharedPreferences.getInstance();
  themeMode.value = ThemeMode.values[prefs.getInt('theme') ?? 2];
  await Api.refresh();
  runApp(ValueListenableBuilder(
    valueListenable: themeMode,
    builder: (_, mode, __) => MaterialApp(
      title: 'کاریابی',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fa'),
      supportedLocales: const [Locale('fa')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      themeMode: mode,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: const Shell(),
    ),
  ));
}

const goldLight = Color(0xFFE8CC85), green = Color(0xFF21603F), greenLine = Color(0xFF3F9C6E);

ThemeData appTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final bg = Color(dark ? 0xFF0C0E14 : 0xFFF6F5F1);
  final card = Color(dark ? 0xFF161A24 : 0xFFFFFFFF);
  final line = Color(dark ? 0xFF2C3342 : 0xFFDDD9CF);
  final text = Color(dark ? 0xFFE6E8EE : 0xFF1B1F2A);
  final muted = Color(dark ? 0xFF8A93A6 : 0xFF5F6675);
  final gold = dark ? goldLight : const Color(0xFF8C6A14);
  OutlineInputBorder field(Color c) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: c));
  RoundedRectangleBorder round(double r, [Color? c]) => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(r), side: c == null ? BorderSide.none : BorderSide(color: c));
  return ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: green, brightness: b).copyWith(
        primary: gold, onPrimary: bg, tertiary: gold,
        primaryContainer: green, onPrimaryContainer: Colors.white,
        secondaryContainer: green, onSecondaryContainer: Colors.white,
        surface: bg, onSurface: text, onSurfaceVariant: muted, outline: line, outlineVariant: line,
        surfaceContainer: card, surfaceContainerHigh: card, surfaceContainerHighest: card),
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(color: gold, fontSize: 24, fontWeight: FontWeight.bold)),
    cardTheme: CardThemeData(color: card, elevation: 0, clipBehavior: Clip.antiAlias, shape: round(18, line)),
    inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: card, contentPadding: const EdgeInsets.all(18),
        border: field(line), enabledBorder: field(line), focusedBorder: field(gold)),
    chipTheme: ChipThemeData(
        backgroundColor: card,
        selectedColor: green,
        checkmarkColor: Colors.white,
        shape: round(12),
        side: WidgetStateBorderSide.resolveWith(
            (s) => BorderSide(color: s.contains(WidgetState.selected) ? greenLine : line)),
        labelStyle: TextStyle(
            color: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : muted))),
    navigationBarTheme: NavigationBarThemeData(
        backgroundColor: card,
        indicatorColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith(
            (s) => IconThemeData(color: s.contains(WidgetState.selected) ? gold : muted))),
    floatingActionButtonTheme:
        FloatingActionButtonThemeData(backgroundColor: green, foregroundColor: Colors.white, shape: round(20)),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            backgroundColor: green, foregroundColor: Colors.white,
            minimumSize: const Size(64, 52), shape: round(16))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            minimumSize: const Size(64, 52), side: BorderSide(color: line), shape: round(16))),
    listTileTheme: ListTileThemeData(iconColor: gold),
  );
}

class JobCard extends StatelessWidget {
  final Map job;
  final VoidCallback onTap;
  const JobCard(this.job, this.onTap, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(job['title'], style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
              if (Api.favs.contains(job['id'])) Icon(Icons.bookmark, color: c.tertiary),
            ]),
            const SizedBox(height: 6),
            Text('${job['city']} | ${job['category']}', style: TextStyle(color: c.onSurfaceVariant)),
            const SizedBox(height: 10),
            Text(salaryText(job), style: TextStyle(color: c.tertiary, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Row(children: [
              Icon(job['trust'] == 1 ? Icons.info_outline : Icons.verified, size: 18, color: trustColors[job['trust']]),
              const SizedBox(width: 6),
              Text(trustLabels[job['trust']]!),
            ]),
          ]),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final String text;
  const EmptyState(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(children: [
        CustomPaint(
            size: const Size(200, 170),
            painter: BriefcasePainter(c.onSurfaceVariant, c.surfaceContainer, c.surface, c.tertiary)),
        const SizedBox(height: 24),
        Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
      ]),
    );
  }
}

class BriefcasePainter extends CustomPainter {
  final Color line, fill, bg, gold;
  BriefcasePainter(this.line, this.fill, this.bg, this.gold);

  @override
  void paint(Canvas canvas, Size size) {
    Paint stroke(Color c, [double w = 4]) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    final filled = Paint()..color = fill;
    const r = Radius.circular(10);
    canvas.drawRRect(RRect.fromLTRBR(58, 12, 126, 48, r), stroke(line, 6));
    final body = RRect.fromLTRBR(16, 36, 168, 148, r);
    canvas.drawRRect(body, filled);
    canvas.drawRRect(body, stroke(line));
    canvas.drawPath(Path()..moveTo(16, 72)..lineTo(92, 94)..lineTo(168, 72), stroke(line));
    canvas.drawRRect(RRect.fromLTRBR(82, 82, 102, 108, const Radius.circular(4)), stroke(gold));
    const lens = Offset(150, 122);
    canvas.drawCircle(lens, 36, Paint()..color = bg);
    canvas.drawCircle(lens, 28, filled);
    canvas.drawCircle(lens, 28, stroke(line, 6));
    canvas.drawArc(Rect.fromCircle(center: lens, radius: 17), -1.5, 1.4, false, stroke(gold));
    canvas.drawLine(const Offset(171, 143), const Offset(190, 162), stroke(line, 11));
  }

  @override
  bool shouldRepaint(BriefcasePainter old) => old.line != line;
}

void setTheme(ThemeMode m) {
  themeMode.value = m;
  prefs.setInt('theme', m.index);
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  List? jobs;
  bool failed = false, trusted = false, bySalary = false;
  String query = '';
  String? category;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final data = await Api.jobs();
      if (mounted) setState(() { jobs = data; failed = false; });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) load();
  }

  Widget jobList(List list, String empty) => RefreshIndicator(
        onRefresh: load,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 96), children: [
          if (list.isEmpty) EmptyState(empty),
          for (final j in list) JobCard(j, () => open(DetailPage(j))),
        ]),
      );

  Widget home() {
    final list = jobs!
        .where((j) =>
            (!trusted || j['trust'] > 1) &&
            (category == null || j['category'] == category) &&
            '${j['title']} ${j['city']} ${j['description']}'.toLowerCase().contains(query.toLowerCase()))
        .toList();
    if (bySalary) {
      list.sort((a, b) => ((b['salary_max'] ?? b['salary_min'] ?? 0) as int)
          .compareTo((a['salary_max'] ?? a['salary_min'] ?? 0) as int));
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: TextFormField(
          initialValue: query,
          onChanged: (v) => setState(() => query = v),
          decoration: const InputDecoration(hintText: 'جستجوی شغل یا شهر', prefixIcon: Icon(Icons.search)),
        ),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          FilterChip(label: const Text('فقط مطمئن'), selected: trusted, onSelected: (v) => setState(() => trusted = v)),
          const SizedBox(width: 8),
          FilterChip(label: const Text('بیشترین حقوق'), selected: bySalary, onSelected: (v) => setState(() => bySalary = v)),
          for (final c in categories) ...[
            const SizedBox(width: 8),
            ChoiceChip(label: Text(c), selected: category == c, onSelected: (v) => setState(() => category = v ? c : null)),
          ]
        ]),
      ),
      Expanded(child: jobList(list, 'کاری پیدا نشد')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget body;
    if (tab == 2) {
      body = AccountTab(onChanged: () => setState(() {}));
    } else if (failed) {
      body = Center(child: FilledButton(onPressed: load, child: const Text('خطا در اتصال. تلاش دوباره')));
    } else if (jobs == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (tab == 1) {
      body = jobList(jobs!.where((j) => Api.favs.contains(j['id'])).toList(),
          Api.user == null ? 'برای ذخیره کارها وارد حساب شوید' : 'هنوز کاری ذخیره نکرده‌اید');
    } else {
      body = home();
    }
    return Scaffold(
      appBar: AppBar(title: Text(const ['کاریابی', 'علاقه‌مندی‌ها', 'حساب من'][tab]), actions: [
        IconButton(
            tooltip: 'تغییر تم',
            icon: Icon(dark ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => setTheme(dark ? ThemeMode.light : ThemeMode.dark)),
      ]),
      body: body,
      floatingActionButton: Api.admin && tab == 0
          ? FloatingActionButton.extended(
              onPressed: () => open(const JobForm()), icon: const Icon(Icons.add, color: goldLight), label: const Text('افزودن کار'))
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.work_outline), label: 'کارها'),
          NavigationDestination(icon: Icon(Icons.bookmark_border), label: 'علاقه‌مندی‌ها'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'حساب من'),
        ],
      ),
    );
  }
}

class AccountTab extends StatefulWidget {
  final VoidCallback onChanged;
  const AccountTab({super.key, required this.onChanged});
  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  final name = TextEditingController(), email = TextEditingController(), pass = TextEditingController();
  bool register = false, busy = false;

  Future<void> submit() async {
    setState(() => busy = true);
    try {
      register
          ? await Api.signUp(name.text.trim(), email.text.trim(), pass.text)
          : await Api.signIn(email.text.trim(), pass.text);
      widget.onChanged();
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  Widget field(TextEditingController c, String label, {bool secret = false, bool ltr = true}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
            controller: c,
            obscureText: secret,
            textDirection: ltr ? TextDirection.ltr : null,
            decoration: InputDecoration(labelText: label)),
      );

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
        if (Api.user != null) ...[
          const CircleAvatar(radius: 36, child: Icon(Icons.person, size: 36)),
          const SizedBox(height: 12),
          Text(Api.user!['user_metadata']?['name'] ?? (Api.admin ? 'مدیر' : 'کاربر'), textAlign: TextAlign.center),
          Text(Api.user!['email'] ?? '', textAlign: TextAlign.center),
          Text('کارهای ذخیره‌شده: ${Api.favs.length}', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(
              onPressed: () async {
                await Api.logout();
                widget.onChanged();
              },
              child: const Text('خروج از حساب')),
        ] else ...[
          if (register) field(name, 'نام', ltr: false),
          field(email, 'ایمیل'),
          field(pass, 'رمز عبور (حداقل ۶ حرف)', secret: true),
          FilledButton(onPressed: busy ? null : submit, child: Text(register ? 'ثبت‌نام' : 'ورود')),
          TextButton(
              onPressed: () => setState(() => register = !register),
              child: Text(register ? 'حساب دارم، ورود' : 'حساب ندارم، ثبت‌نام')),
        ],
        const Divider(height: 40),
        const Text('ظاهر برنامه'),
        const SizedBox(height: 8),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('خودکار')),
            ButtonSegment(value: ThemeMode.light, label: Text('روشن')),
            ButtonSegment(value: ThemeMode.dark, label: Text('تاریک')),
          ],
          selected: {themeMode.value},
          onSelectionChanged: (s) => setState(() => setTheme(s.first)),
        ),
      ]);
}

class DetailPage extends StatefulWidget {
  final Map job;
  const DetailPage(this.job, {super.key});
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  Map get job => widget.job;

  Future<void> fav() async {
    if (Api.user == null) {
      toast(context, 'اول وارد حساب شوید');
      return;
    }
    try {
      await Api.toggleFav(job['id']);dBox(height: 6),
            Row(children: [
              Icon(job['trust'] == 1 ? Icons.info_outline : Icons.verified, size: 18, color: trustColors[job['trust']]),
              const SizedBox(width: 6),
              Text(trustLabels[job['trust']]!),
            ]),
          ]),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final String text;
  const EmptyState(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(children: [
        CustomPaint(
            size: const Size(200, 170),
            painter: BriefcasePainter(c.onSurfaceVariant, c.surfaceContainer, c.surface, c.tertiary)),
        const SizedBox(height: 24),
        Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
      ]),
    );
  }
}

class BriefcasePainter extends CustomPainter {
  final Color line, fill, bg, gold;
  BriefcasePainter(this.line, this.fill, this.bg, this.gold);

  @override
  void paint(Canvas canvas, Size size) {
    Paint stroke(Color c, [double w = 4]) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    final filled = Paint()..color = fill;
    const r = Radius.circular(10);
    canvas.drawRRect(RRect.fromLTRBR(58, 12, 126, 48, r), stroke(line, 6));
    final body = RRect.fromLTRBR(16, 36, 168, 148, r);
    canvas.drawRRect(body, filled);
    canvas.drawRRect(body, stroke(line));
    canvas.drawPath(Path()..moveTo(16, 72)..lineTo(92, 94)..lineTo(168, 72), stroke(line));
    canvas.drawRRect(RRect.fromLTRBR(82, 82, 102, 108, const Radius.circular(4)), stroke(gold));
    const lens = Offset(150, 122);
    canvas.drawCircle(lens, 36, Paint()..color = bg);
    canvas.drawCircle(lens, 28, filled);
    canvas.drawCircle(lens, 28, stroke(line, 6));
    canvas.drawArc(Rect.fromCircle(center: lens, radius: 17), -1.5, 1.4, false, stroke(gold));
    canvas.drawLine(const Offset(171, 143), const Offset(190, 162), stroke(line, 11));
  }

  @override
  bool shouldRepaint(BriefcasePainter old) => old.line != line;
}

void setTheme(ThemeMode m) {
  themeMode.value = m;
  prefs.setInt('theme', m.index);
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  List? jobs;
  bool failed = false, trusted = false, bySalary = false;
  String query = '';
  String? category;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final data = await Api.jobs();
      if (mounted) setState(() { jobs = data; failed = false; });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) load();
  }

  Widget jobList(List list, String empty) => RefreshIndicator(
        onRefresh: load,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 96), children: [
          if (list.isEmpty) EmptyState(empty),
          for (final j in list) JobCard(j, () => open(DetailPage(j))),
        ]),
      );

  Widget home() {
    final list = jobs!
        .where((j) =>
            (!trusted || j['trust'] > 1) &&
            (category == null || j['category'] == category) &&
            '${j['title']} ${j['city']} ${j['description']}'.toLowerCase().contains(query.toLowerCase()))
        .toList();
    if (bySalary) {
      list.sort((a, b) => ((b['salary_max'] ?? b['salary_min'] ?? 0) as int)
          .compareTo((a['salary_max'] ?? a['salary_min'] ?? 0) as int));
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: TextFormField(
          initialValue: query,
          onChanged: (v) => setState(() => query = v),
          decoration: const InputDecoration(hintText: 'جستجوی شغل یا شهر', prefixIcon: Icon(Icons.search)),
        ),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          FilterChip(label: const Text('فقط مطمئن'), selected: trusted, onSelected: (v) => setState(() => trusted = v)),
          const SizedBox(width: 8),
          FilterChip(label: const Text('بیشترین حقوق'), selected: bySalary, onSelected: (v) => setState(() => bySalary = v)),
          for (final c in categories) ...[
            const SizedBox(width: 8),
            ChoiceChip(label: Text(c), selected: category == c, onSelected: (v) => setState(() => category = v ? c : null)),
          ]
        ]),
      ),
      Expanded(child: jobList(list, 'کاری پیدا نشد')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget body;
    if (tab == 2) {
      body = AccountTab(onChanged: () => setState(() {}));
    } else if (failed) {
      body = Center(child: FilledButton(onPressed: load, child: const Text('خطا در اتصال. تلاش دوباره')));
    } else if (jobs == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (tab == 1) {
      body = jobList(jobs!.where((j) => Api.favs.contains(j['id'])).toList(),
          Api.user == null ? 'برای ذخیره کارها وارد حساب شوید' : 'هنوز کاری ذخیره نکرده‌اید');
    } else {
      body = home();
    }
    return Scaffold(
      appBar: AppBar(title: Text(const ['کاریابی', 'علاقه‌مندی‌ها', 'حساب من'][tab]), actions: [
        IconButton(
            tooltip: 'تغییر تم',
            icon: Icon(dark ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => setTheme(dark ? ThemeMode.light : ThemeMode.dark)),
      ]),
      body: body,
      floatingActionButton: Api.admin && tab == 0
          ? FloatingActionButton.extended(
              onPressed: () => open(const JobForm()), icon: const Icon(Icons.add, color: goldLight), label: const Text('افزودن کار'))
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.work_outline), label: 'کارها'),
          NavigationDestination(icon: Icon(Icons.bookmark_border), label: 'علاقه‌مندی‌ها'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'حساب من'),
        ],
      ),
    );
  }
}

class AccountTab extends StatefulWidget {
  final VoidCallback onChanged;
  const AccountTab({super.key, required this.onChanged});
  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  final name = TextEditingController(), email = TextEditingController(), pass = TextEditingController();
  bool register = false, busy = false;

  Future<void> submit() async {
    setState(() => busy = true);
    try {
      register
          ? await Api.signUp(name.text.trim(), email.text.trim(), pass.text)
          : await Api.signIn(email.text.trim(), pass.text);
      widget.onChanged();
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  Widget field(TextEditingController c, String label, {bool secret = false, bool ltr = true}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
            controller: c,
            obscureText: secret,
            textDirection: ltr ? TextDirection.ltr : null,
            decoration: InputDecoration(labelText: label)),
      );

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
        if (Api.user != null) ...[
          const CircleAvatar(radius: 36, child: Icon(Icons.person, size: 36)),
          const SizedBox(height: 12),
          Text(Api.user!['user_metadata']?['name'] ?? (Api.admin ? 'مدیر' : 'کاربر'), textAlign: TextAlign.center),
          Text(Api.user!['email'] ?? '', textAlign: TextAlign.center),
          Text('کارهای ذخیره‌شده: ${Api.favs.length}', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(
              onPressed: () async {
                await Api.logout();
                widget.onChanged();
              },
              child: const Text('خروج از حساب')),
        ] else ...[
          if (register) field(name, 'نام', ltr: false),
          field(email, 'ایمیل'),
          field(pass, 'رمز عبور (حداقل ۶ حرف)', secret: true),
          FilledButton(onPressed: busy ? null : submit, child: Text(register ? 'ثبت‌نام' : 'ورود')),
          TextButton(
              onPressed: () => setState(() => register = !register),
              child: Text(register ? 'حساب دارم، ورود' : 'حساب ندارم، ثبت‌نام')),
        ],
        const Divider(height: 40),
        const Text('ظاهر برنامه'),
        const SizedBox(height: 8),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('خودکار')),
            ButtonSegment(value: ThemeMode.light, label: Text('روشن')),
            ButtonSegment(value: ThemeMode.dark, label: Text('تاریک')),
          ],
          selected: {themeMode.value},
          onSelectionChanged: (s) => setState(() => setTheme(s.first)),
        ),
      ]);
}

class DetailPage extends StatefulWidget {
  final Map job;
  const DetailPage(this.job, {super.key});
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  Map get job => widget.job;

  Future<void> fav() async {
    if (Api.user == null) {
      toast(context, 'اول وارد حساب شوید');
      return;
    }
    try {
      await Api.toggleFav(job['id']);= jobList(jobs!.where((j) => Api.favs.contains(j['id'])).toList(),
          Api.user == null ? 'برای ذخیره کارها وارد حساب شوید' : 'هنوز کاری ذخیره نکرده‌اید');
    } else {
      body = home();
    }
    return Scaffold(
      appBar: AppBar(title: Text(const ['کاریابی', 'علاقه‌مندی‌ها', 'حساب من'][tab]), actions: [
        IconButton(
            tooltip: 'تغییر تم',
            icon: Icon(dark ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => setTheme(dark ? ThemeMode.light : ThemeMode.dark)),
      ]),
      body: body,
      floatingActionButton: Api.admin && tab == 0
          ? FloatingActionButton.extended(
              onPressed: () => open(const JobForm()), icon: const Icon(Icons.add), label: const Text('افزودن کار'))
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.work), label: 'کارها'),
          NavigationDestination(icon: Icon(Icons.bookmark), label: 'علاقه‌مندی‌ها'),
          NavigationDestination(icon: Icon(Icons.person), label: 'حساب من'),
        ],
      ),
    );
  }
}

class AccountTab extends StatefulWidget {
  final VoidCallback onChanged;
  const AccountTab({super.key, required this.onChanged});
  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  final name = TextEditingController(), email = TextEditingController(), pass = TextEditingController();
  bool register = false, busy = false;

  Future<void> submit() async {
    setState(() => busy = true);
    try {
      register
          ? await Api.signUp(name.text.trim(), email.text.trim(), pass.text)
          : await Api.signIn(email.text.trim(), pass.text);
      widget.onChanged();
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  Widget field(TextEditingController c, String label, {bool secret = false, bool ltr = true}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
            controller: c,
            obscureText: secret,
            textDirection: ltr ? TextDirection.ltr : null,
            decoration: InputDecoration(labelText: label)),
      );

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
        if (Api.user != null) ...[
          const CircleAvatar(radius: 36, child: Icon(Icons.person, size: 36)),
          const SizedBox(height: 12),
          Text(Api.user!['user_metadata']?['name'] ?? (Api.admin ? 'مدیر' : 'کاربر'), textAlign: TextAlign.center),
          Text(Api.user!['email'] ?? '', textAlign: TextAlign.center),
          Text('کارهای ذخیره‌شده: ${Api.favs.length}', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(
              onPressed: () async {
                await Api.logout();
                widget.onChanged();
              },
              child: const Text('خروج از حساب')),
        ] else ...[
          if (register) field(name, 'نام', ltr: false),
          field(email, 'ایمیل'),
          field(pass, 'رمز عبور (حداقل ۶ حرف)', secret: true),
          FilledButton(onPressed: busy ? null : submit, child: Text(register ? 'ثبت‌نام' : 'ورود')),
          TextButton(
              onPressed: () => setState(() => register = !register),
              child: Text(register ? 'حساب دارم، ورود' : 'حساب ندارم، ثبت‌نام')),
        ],
        const Divider(height: 40),
        const Text('ظاهر برنامه'),
        const SizedBox(height: 8),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('خودکار')),
            ButtonSegment(value: ThemeMode.light, label: Text('روشن')),
            ButtonSegment(value: ThemeMode.dark, label: Text('تاریک')),
          ],
          selected: {themeMode.value},
          onSelectionChanged: (s) => setState(() => setTheme(s.first)),
        ),
      ]);
}

class DetailPage extends StatefulWidget {
  final Map job;
  const DetailPage(this.job, {super.key});
  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  Map get job => widget.job;

  Future<void> fav() async {
    if (Api.user == null) {
      toast(context, 'اول وارد حساب شوید');
      return;
    }
    try {
      await Api.toggleFav(job['id']);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  Future<void> remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(title: const Text('این کار حذف شود؟'), actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حذف')),
      ]),
    );
    if (ok != true) return;
    try {
      await Api.delete(job['id']);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  Widget info(IconData icon, String title, String value, [VoidCallback? tap]) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(value),
        trailing: tap == null ? null : const Icon(Icons.open_in_new, size: 18),
        onTap: tap,
      );

  @override
  Widget build(BuildContext context) {
    final String phone = job['phone'], address = job['address'], map = job['map_url'];
    final tel = Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^0-9+]'), ''));
    var wa = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (wa.startsWith('00')) {
      wa = wa.substring(2);
    } else if (wa.startsWith('0')) {
      wa = '90${wa.substring(1)}';
    } else if (wa.length == 10 && wa.startsWith('5')) {
      wa = '90$wa';
    }
    final mapUri = map.startsWith('http')
        ? Uri.parse(map)
        : Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': '$address ${job['city']}'});
    return Scaffold(
      appBar: AppBar(title: const Text('جزئیات کار'), actions: [
        IconButton(
            tooltip: 'علاقه‌مندی',
            icon: Icon(Api.favs.contains(job['id']) ? Icons.bookmark : Icons.bookmark_border),
            onPressed: fav),
        if (Api.admin) ...[
          IconButton(
              icon: const Icon(Icons.edit),
              onPressed: () => Navigator.pushReplacement(
                  context, MaterialPageRoute(builder: (_) => JobForm(job: job)))),
          IconButton(icon: const Icon(Icons.delete), onPressed: remove),
        ]
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(job['title'], style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          Chip(avatar: Icon(Icons.verified, color: trustColors[job['trust']]), label: Text(trustLabels[job['trust']]!)),
          Chip(label: Text(job['category'])),
        ]),
        info(Icons.payments, 'حقوق ماهانه', salaryText(job)),
        info(Icons.schedule, 'ساعت کاری', hoursText(job)),
        info(Icons.location_on, 'محل کار', '${job['city']} $address', () => openUri(context, mapUri)),
        info(Icons.phone, 'شماره کارفرما', '\u200E$phone', () => openUri(context, tel)),
        Padding(padding: const EdgeInsets.all(16), child: Text(job['description'])),
        FilledButton.icon(
            onPressed: () => openUri(context, tel), icon: const Icon(Icons.call), label: const Text('تماس با کارفرما')),
        OutlinedButton.icon(
            onPressed: () => openUri(context, Uri.https('wa.me', '/$wa')),
            icon: const Icon(Icons.chat),
            label: const Text('پیام در واتساپ')),
        const SizedBox(height: 12),
        const Text('برای استخدام به هیچ‌کس پول ندهید و مدارک اصلی خود را تحویل ندهید.', textAlign: TextAlign.center),
      ]),
    );
  }
}

class JobForm extends StatefulWidget {
  final Map? job;
  const JobForm({super.key, this.job});
  @override
  State<JobForm> createState() => _JobFormState();
}

class _JobFormState extends State<JobForm> {
  static const fields = {
    'title': 'عنوان کار',
    'city': 'شهر',
    'address': 'آدرس محل کار',
    'map_url': 'لینک گوگل مپ (اختیاری)',
    'phone': 'شماره کارفرما',
    'salary_min': 'حقوق ماهانه از (لیر)',
    'salary_max': 'حقوق ماهانه تا (لیر)',
    'description': 'توضیحات کار',
  };
  late final inputs = {
    for (final k in fields.keys) k: TextEditingController(text: '${widget.job?[k] ?? ''}')
  };
  late int trust = widget.job?['trust'] ?? 1;
  late String category = widget.job?['category'] ?? 'سایر';
  late String from = widget.job?['work_from'] ?? '', to = widget.job?['work_to'] ?? '';
  bool busy = false;

  Future<void> pick(bool start) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: start ? 9 : 18, minute: 0));
    if (t == null) return;
    final s = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => start ? from = s : to = s);
  }

  Future<void> save() async {
    String v(String k) => inputs[k]!.text.trim();
    int? n(String k) => int.tryParse(latin(v(k)).replaceAll(RegExp(r'[^0-9]'), ''));
    final low = n('salary_min'), high = n('salary_max');
    if (v('title') == '' || v('phone') == '') {
      toast(context, 'عنوان و شماره تماس لازم است');
      return;
    }
    if (low != null && high != null && low > high) {
      toast(context, 'حقوق «از» بیشتر از «تا» است');
      return;
    }
    setState(() => busy = true);
    try {
      await Api.save({
        for (final k in ['title', 'city', 'address', 'map_url', 'description']) k: v(k),
        'phone': latin(v('phone')),
        'salary_min': low,
        'salary_max': high,
        'work_from': from,
        'work_to': to,
        'trust': trust,
        'category': category,
      }, widget.job?['id']);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        toast(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.job == null ? 'افزودن کار' : 'ویرایش کار')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final f in fields.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: inputs[f.key],
                  maxLines: f.key == 'description' ? 5 : 1,
                  keyboardType: f.key.startsWith('salary')
                      ? TextInputType.number
                      : (f.key == 'phone' ? TextInputType.phone : null),
                  decoration: InputDecoration(labelText: f.value),
                ),
              ),
            DropdownButtonFormField<String>(
              initialValue: category,
              decoration: const InputDecoration(labelText: 'دسته‌بندی'),
              items: [for (final c in categories) DropdownMenuItem(value: c, child: Text(c))],
              onChanged: (v) => category = v!,
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => pick(true), child: Text('ساعت از: $from'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => pick(false), child: Text('ساعت تا: $to'))),
            ]),
            const SizedBox(height: 16),
            const Text('درجه اطمینان'),
            SegmentedButton<int>(
              segments: [for (final t in trustLabels.entries) ButtonSegment(value: t.key, label: Text(t.value))],
              selected: {trust},
              onSelectionChanged: (s) => setState(() => trust = s.first),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: busy ? null : save, child: const Text('ذخیره')),
          ]),
        ),
      );
}
