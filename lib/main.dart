import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  static Set<String> called = {};

  static void markCalled(int id) {
    called.add('$id');
    prefs.setStringList('called', called.toList());
  }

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

String ago(String iso) {
  final d = DateTime.now().difference(DateTime.parse(iso)).inDays;
  return d <= 0 ? 'جدید: امروز' : '$d روز پیش';
}

Future<bool> confirm(BuildContext context, String title) async =>
    await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: Text(title), actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('انصراف')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حذف')),
            ])) ==
    true;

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
  Api.called = (prefs.getStringList('called') ?? []).toSet();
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
      builder: (context, child) {
        final theme = Theme.of(context);
        final bg = theme.scaffoldBackgroundColor;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            systemNavigationBarColor: bg,
            systemNavigationBarContrastEnforced: false,
            systemNavigationBarIconBrightness:
                theme.brightness == Brightness.dark ? Brightness.light : Brightness.dark,
          ),
          child: ColoredBox(color: bg, child: SafeArea(top: false, child: child!)),
        );
      },
      home: const Shell(),
    ),
  ));
}

const goldLight = Color(0xFFE8CC85), green = Color(0xFF21603F), greenLine = Color(0xFF3F9C6E);

ThemeData appTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final bg = Color(dark ? 0xFF0C0E14 : 0xFFE6DFD0);
  final card = Color(dark ? 0xFF161A24 : 0xFFF2ECDF);
  final line = Color(dark ? 0xFF2C3342 : 0xFFCCBFA4);
  final text = Color(dark ? 0xFFE6E8EE : 0xFF1D302A);
  final muted = Color(dark ? 0xFF8A93A6 : 0xFF55665F);
  final gold = dark ? goldLight : const Color(0xFF8A5608);
  OutlineInputBorder field(Color c) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: c));
  RoundedRectangleBorder round(double r, [Color? c]) => RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(r), side: c == null ? BorderSide.none : BorderSide(color: c));
  return ThemeData(
    fontFamily: 'Vazirmatn',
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
        titleTextStyle: TextStyle(fontFamily: 'Vazirmatn', color: gold, fontSize: 24, fontWeight: FontWeight.bold)),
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
            fontFamily: 'Vazirmatn',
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
              const Spacer(),
              Text(Api.called.contains('${job['id']}') ? 'تماس گرفته‌اید' : ago(job['created_at']),
                  style: TextStyle(color: c.onSurfaceVariant, fontSize: 12)),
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
      final data = (await Api.jobs()).where((j) => j['status'] != 'pending').toList();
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
      body = AccountTab(onChanged: load);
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

String authError(Object e) {
  final m = '$e'.toLowerCase();
  if (m.contains('invalid login')) return 'ایمیل یا رمز عبور اشتباه است';
  if (m.contains('already registered')) return 'این ایمیل قبلاً ثبت‌نام کرده است؛ وارد شوید';
  if (m.contains('signups not allowed')) return 'ثبت‌نام فعلاً بسته است';
  if (m.contains('rate limit')) return 'تلاش زیاد بود؛ کمی بعد دوباره امتحان کنید';
  if (m.contains('password')) return 'رمز عبور ضعیف است؛ رمز دیگری انتخاب کنید';
  if (m.contains('socket') || m.contains('timeout') || m.contains('clientexception')) {
    return 'اتصال اینترنت را بررسی کنید';
  }
  if (m.contains('email')) return 'ایمیل معتبر نیست';
  return '$e';
}

class AccountTab extends StatefulWidget {
  final VoidCallback onChanged;
  const AccountTab({super.key, required this.onChanged});
  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(), email = TextEditingController(), pass = TextEditingController();
  bool register = false, busy = false, hidden = true;
  String? error;

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    pass.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy || !form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final mail = latin(email.text.trim()).toLowerCase();
      if (register) {
        await Api.signUp(name.text.trim(), mail, pass.text);
      } else {
        await Api.signIn(mail, pass.text);
      }
      pass.clear();
      widget.onChanged();
    } catch (e) {
      error = authError(e);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> deleteAccount() async {
    if (!await confirm(context, 'حساب شما برای همیشه حذف شود؟')) return;
    try {
      await Api.send('POST', '/rest/v1/rpc/delete_own_account', {});
      await Api.logout();
      widget.onChanged();
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  List<Widget> profile() => [
        const CircleAvatar(radius: 36, child: Icon(Icons.person, size: 36)),
        const SizedBox(height: 12),
        Text(Api.user!['user_metadata']?['name'] ?? (Api.admin ? 'مدیر' : 'کاربر'), textAlign: TextAlign.center),
        Text(Api.user!['email'] ?? '', textAlign: TextAlign.center),
        Text('کارهای ذخیره‌شده: ${Api.favs.length}', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        if (Api.admin) ...[
          FilledButton.icon(
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const AdminPage()));
                widget.onChanged();
              },
              icon: const Icon(Icons.dashboard_outlined),
              label: const Text('پنل مدیریت')),
          const SizedBox(height: 8),
        ],
        OutlinedButton(
            onPressed: () async {
              await Api.logout();
              widget.onChanged();
            },
            child: const Text('خروج از حساب')),
        if (!Api.admin) TextButton(onPressed: deleteAccount, child: const Text('حذف حساب')),
      ];

  Widget loginForm() => Form(
        key: form,
        child: AutofillGroup(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('ورود')),
                ButtonSegment(value: true, label: Text('ثبت‌نام')),
              ],
              selected: {register},
              onSelectionChanged: busy
                  ? null
                  : (s) => setState(() {
                        register = s.first;
                        error = null;
                      }),
            ),
            const SizedBox(height: 16),
            if (register) ...[
              TextFormField(
                controller: name,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.name],
                decoration: const InputDecoration(labelText: 'نام', prefixIcon: Icon(Icons.person_outline)),
                validator: (v) => v!.trim().isEmpty ? 'نام را بنویسید' : null,
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'ایمیل', prefixIcon: Icon(Icons.mail_outline)),
              validator: (v) =>
                  RegExp(r'^\S+@\S+\.\S+$').hasMatch(latin(v!.trim())) ? null : 'ایمیل را درست بنویسید',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: pass,
              obscureText: hidden,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => submit(),
              decoration: InputDecoration(
                labelText: 'رمز عبور',
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(
                    icon: Icon(hidden ? Icons.visibility : Icons.visibility_off),
                    onPressed: () => setState(() => hidden = !hidden)),
              ),
              validator: (v) => v!.length < 6 ? 'حداقل ۶ حرف' : null,
            ),
            if (error != null)
              Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: busy ? null : submit,
              child: busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(register ? 'ساخت حساب' : 'ورود'),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
        if (Api.user != null) ...profile() else loginForm(),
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

  @override
  void initState() {
    super.initState();
    if (!Api.admin) Api.send('POST', '/rest/v1/rpc/log_view', {'p_job': job['id']}).catchError((_) => null);
  }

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

  void contact(Uri u) {
    setState(() => Api.markCalled(job['id']));
    openUri(context, u);
  }

  Future<void> copy() async {
    await Clipboard.setData(
        ClipboardData(text: '${job['title']}\n${job['city']}\n${salaryText(job)}\n${job['phone']}'));
    if (mounted) toast(context, 'متن آگهی کپی شد');
  }

  Future<void> report() async {
    if (Api.user == null) {
      toast(context, 'اول وارد حساب شوید');
      return;
    }
    final reason = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(title: const Text('دلیل گزارش'), children: [
        for (final r in ['درخواست پول', 'اطلاعات نادرست', 'شماره اشتباه', 'کار قبلاً پر شده'])
          SimpleDialogOption(onPressed: () => Navigator.pop(c, r), child: Text(r)),
      ]),
    );
    if (reason == null) return;
    try {
      await Api.send('POST', '/rest/v1/reports', {'job_id': job['id'], 'reason': reason});
      if (mounted) toast(context, 'گزارش ثبت شد');
    } catch (_) {
      if (mounted) toast(context, 'ثبت نشد. شاید قبلاً گزارش داده‌اید');
    }
  }

  Widget info(IconData icon, String title, String value, [VoidCallback? tap]) => Card(
          child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(value),
        trailing: tap == null ? null : const Icon(Icons.open_in_new, size: 18),
        onTap: tap,
      ));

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
        IconButton(tooltip: 'کپی آگهی', icon: const Icon(Icons.copy), onPressed: copy),
        if (Api.admin) ...[
          IconButton(
              icon: const Icon(Icons.edit),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => JobForm(job: job)));
                if (context.mounted) Navigator.pop(context);
              }),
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
        info(Icons.phone, 'شماره کارفرما', '\u200E$phone', () => contact(tel)),
        Padding(padding: const EdgeInsets.all(16), child: Text(job['description'])),
        FilledButton.icon(
            onPressed: () => contact(tel), icon: const Icon(Icons.call), label: const Text('تماس با کارفرما')),
        OutlinedButton.icon(
            onPressed: () => contact(Uri.https('wa.me', '/$wa')),
            icon: const Icon(Icons.chat),
            label: const Text('پیام در واتساپ')),
        const SizedBox(height: 12),
        TextButton.icon(
            onPressed: report, icon: const Icon(Icons.flag_outlined), label: const Text('گزارش آگهی مشکوک')),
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
  late bool published = widget.job?['status'] != 'pending';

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
        'status': published ? 'published' : 'pending',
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
        appBar: AppBar(title: Text(widget.job?['id'] == null ? 'افزودن کار' : 'ویرایش کار')),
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
            SwitchListTile(
                title: const Text('منتشر شود'),
                value: published,
                onChanged: (v) => setState(() => published = v)),
            FilledButton(onPressed: busy ? null : save, child: const Text('ذخیره')),
          ]),
        ),
      );
}

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  late Future<dynamic> reports = load();

  Future<dynamic> load() =>
      Api.send('GET', '/rest/v1/reports?select=id,reason,jobs(*)&order=created_at.desc');

  void reload() {
    if (mounted) {
      setState(() {
        reports = load();
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('گزارش‌ها')),
        body: FutureBuilder<dynamic>(
          future: reports,
          builder: (context, snap) {
            if (snap.hasError) return const EmptyState('خطا در دریافت گزارش‌ها');
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final List list = snap.data;
            if (list.isEmpty) return const EmptyState('گزارشی نیست');
            return ListView(padding: const EdgeInsets.all(12), children: [
              for (final r in list)
                Card(
                  child: ListTile(
                    title: Text(r['jobs']['title']),
                    subtitle: Text(r['reason']),
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => DetailPage(r['jobs'])));
                      reload();
                    },
                    trailing: IconButton(
                      tooltip: 'بستن گزارش',
                      icon: const Icon(Icons.done),
                      onPressed: () async {
                        try {
                          await Api.send('DELETE', '/rest/v1/reports?id=eq.${r['id']}');
                          reload();
                        } catch (e) {
                          if (context.mounted) toast(context, e);
                        }
                      },
                    ),
                  ),
                ),
            ]);
          },
        ),
      );
}

Map<String, dynamic> parseAd(String text) {
  final t = latin(text);
  final phone = RegExp(r'(\+?90[\s-]*|0)?\(?5\d{2}\)?[\s-]*\d{3}[\s-]*\d{2}[\s-]*\d{2}').firstMatch(t)?.group(0);
  final pay = RegExp(r'(\d{1,3}(?:[.,]\d{3})+|\d{4,6})\s*(TL|₺|لیر)', caseSensitive: false).firstMatch(t)?.group(1);
  const cities = {
    'istanbul': 'استانبول', 'ankara': 'آنکارا', 'izmir': 'ازمیر', 'antalya': 'آنتالیا',
    'bursa': 'بورسا', 'konya': 'قونیه', 'eskisehir': 'اسکی‌شهیر'
  };
  final lower = t.replaceAll('İ', 'i').toLowerCase().replaceAll('ş', 's');
  var city = '';
  for (final e in cities.entries) {
    if (lower.contains(e.key) || t.contains(e.value)) {
      city = e.value;
      break;
    }
  }
  return {
    'title': text.trim().split('\n').first,
    'description': text.trim(),
    'phone': phone?.trim() ?? '',
    'city': city,
    'salary_min': pay == null ? null : int.tryParse(pay.replaceAll(RegExp(r'[.,]'), '')),
    'status': 'pending',
  };
}

class BarChart extends StatelessWidget {
  final String title, field;
  final List days;
  const BarChart(this.title, this.days, this.field, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.tertiary;
    var top = 1;
    for (final d in days) {
      final int v = d[field];
      if (v > top) top = v;
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final d in days)
              Expanded(
                child: Column(children: [
                  Text('${d[field]}', style: const TextStyle(fontSize: 11)),
                  Container(
                    height: 4 + 110 * (d[field] as int) / top,
                    margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
                  ),
                  Text(d['day'], textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 10)),
                ]),
              ),
          ]),
        ]),
      ),
    );
  }
}

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});
  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  Map? stats;
  List pending = [];
  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final s = await Api.send('POST', '/rest/v1/rpc/admin_stats', {});
      final p = await Api.send('GET', '/rest/v1/jobs?status=eq.pending&order=created_at.desc');
      if (mounted) {
        setState(() {
          stats = s;
          pending = p;
          failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) load();
  }

  Future<void> paste() async {
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('متن آگهی را بچسبانید'),
        content: TextField(controller: text, maxLines: 8),
        actions: [FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('ساخت پیش‌نویس'))],
      ),
    );
    if (ok != true || text.text.trim().isEmpty || !mounted) return;
    open(JobForm(job: parseAd(text.text)));
  }

  Widget number(String label, Object? value) => Expanded(
        child: Card(
          child: ListTile(
            title: Text('$value', style: Theme.of(context).textTheme.headlineMedium),
            subtitle: Text(label),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('پنل مدیریت')),
        body: failed
            ? Center(child: FilledButton(onPressed: load, child: const Text('تلاش دوباره')))
            : stats == null
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: load,
                    child: ListView(padding: const EdgeInsets.all(12), children: [
                      Row(children: [
                        number('کاربران', stats!['users']),
                        number('بازدید آگهی‌ها', stats!['views']),
                      ]),
                      BarChart('کاربران جدید (۷ روز)', stats!['days'], 'users'),
                      BarChart('بازدید (۷ روز)', stats!['days'], 'views'),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                          onPressed: paste,
                          icon: const Icon(Icons.content_paste),
                          label: const Text('افزودن از متن آگهی')),
                      const SizedBox(height: 8),
                      OutlinedButton(
                          onPressed: () => open(const ReportsPage()), child: const Text('گزارش‌های کاربران')),
                      Padding(padding: const EdgeInsets.all(12), child: Text('در انتظار بررسی (${pending.length})')),
                      for (final j in pending) JobCard(j, () => open(DetailPage(j))),
                    ]),
                  ),
      );
}
