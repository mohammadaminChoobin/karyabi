import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

// اتصال به پروژه Supabase (این کلید عمومی است)
const supabaseUrl = 'https://uxgnbyxdmpdfqdxfygei.supabase.co';
const supabaseKey = 'sb_publishable_D3eJkeNz2lZ2OokXypNhTw_y2rrjbSH';

const trustLabels = {1: 'بررسی‌نشده', 2: 'مطمئن', 3: 'بسیار مطمئن'};
const trustColors = {1: Colors.grey, 2: Colors.teal, 3: Colors.orange};

class Api {
  static String? token;

  static Map<String, String> get headers => {
        'apikey': supabaseKey,
        'Content-Type': 'application/json',
        'Prefer': 'return=representation',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  static Uri url(String query) =>
      Uri.parse('$supabaseUrl/rest/v1/jobs$query');

  static dynamic read(http.Response r) {
    if (r.statusCode == 401 && token != null) {
      token = null;
      throw 'زمان ورود تمام شد. دوباره وارد شوید.';
    }
    if (r.statusCode >= 300) throw 'خطای سرور (${r.statusCode})';
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  static Future<List> jobs() async => read(await http.get(
      url('?select=*&order=trust.desc,created_at.desc'),
      headers: headers));

  static Future<void> save(Map data, int? id) async {
    final body = jsonEncode(data);
    final List rows = read(id == null
        ? await http.post(url(''), headers: headers, body: body)
        : await http.patch(url('?id=eq.$id'), headers: headers, body: body));
    if (rows.isEmpty) throw 'اجازه این کار را ندارید';
  }

  static Future<void> delete(int id) async {
    final List rows =
        read(await http.delete(url('?id=eq.$id'), headers: headers));
    if (rows.isEmpty) throw 'اجازه این کار را ندارید';
  }

  static Future<void> login(String email, String password) async {
    final r = await http.post(
        Uri.parse('$supabaseUrl/auth/v1/token?grant_type=password'),
        headers: headers,
        body: jsonEncode({'email': email, 'password': password}));
    if (r.statusCode != 200) throw 'ایمیل یا رمز اشتباه است';
    token = jsonDecode(r.body)['access_token'];
  }
}

void toast(BuildContext context, Object error) => ScaffoldMessenger.of(context)
    .showSnackBar(SnackBar(content: Text('$error')));

void main() => runApp(MaterialApp(
      title: 'کاریابی',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fa'),
      supportedLocales: const [Locale('fa')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF14566B)),
      home: const HomePage(),
    ));

class TrustBadge extends StatelessWidget {
  final int level;
  const TrustBadge(this.level, {super.key});

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(level == 1 ? Icons.info_outline : Icons.verified,
              color: trustColors[level], size: 18),
          const SizedBox(width: 4),
          Text(trustLabels[level]!),
        ],
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late Future<List> jobs = Api.jobs();

  Future<void> reload() async {
    setState(() {
      jobs = Api.jobs();
    });
    try {
      await jobs;
    } catch (_) {}
  }

  Future<void> open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) reload();
  }

  Future<void> adminButton() async {
    if (Api.token != null) {
      setState(() => Api.token = null);
      return;
    }
    final email = TextEditingController();
    final password = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('ورود مدیر'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: email,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'ایمیل')),
          TextField(
              controller: password,
              textDirection: TextDirection.ltr,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'رمز عبور')),
        ]),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('ورود'))
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Api.login(email.text.trim(), password.text);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = Api.token != null;
    return Scaffold(
      appBar: AppBar(title: Text(admin ? 'پنل مدیریت' : 'کاریابی'), actions: [
        IconButton(
            tooltip: admin ? 'خروج' : 'ورود مدیر',
            icon: Icon(admin ? Icons.logout : Icons.lock_outline),
            onPressed: adminButton)
      ]),
      floatingActionButton: admin
          ? FloatingActionButton.extended(
              onPressed: () => open(const JobForm()),
              icon: const Icon(Icons.add),
              label: const Text('افزودن کار'))
          : null,
      body: RefreshIndicator(
        onRefresh: reload,
        child: FutureBuilder<List>(
          future: jobs,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(
                  child: FilledButton(
                      onPressed: reload,
                      child: const Text('خطا در اتصال. تلاش دوباره')));
            }
            final list = snap.data!;
            if (list.isEmpty) {
              return ListView(children: const [
                Padding(
                    padding: EdgeInsets.all(48),
                    child: Text('هنوز کاری ثبت نشده',
                        textAlign: TextAlign.center))
              ]);
            }
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
              itemCount: list.length,
              itemBuilder: (_, i) {
                final job = list[i];
                return Card(
                  child: ListTile(
                    title: Text(job['title']),
                    subtitle: Text('${job['city']}\n${job['salary']}'),
                    trailing: TrustBadge(job['trust']),
                    onTap: () => open(DetailPage(job)),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class DetailPage extends StatelessWidget {
  final Map job;
  const DetailPage(this.job, {super.key});

  Future<void> remove(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('این کار حذف شود؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('انصراف')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Api.delete(job['id']);
      if (context.mounted) Navigator.pop(context);
    } catch (e) {
      if (context.mounted) toast(context, e);
    }
  }

  Future<void> call(BuildContext context) async {
    try {
      await launchUrl(Uri(scheme: 'tel', path: job['phone']));
    } catch (_) {
      if (context.mounted) toast(context, 'تماس ممکن نشد');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('جزئیات کار'), actions: [
          if (Api.token != null) ...[
            IconButton(
                tooltip: 'ویرایش',
                icon: const Icon(Icons.edit),
                onPressed: () => Navigator.pushReplacement(context,
                    MaterialPageRoute(builder: (_) => JobForm(job: job)))),
            IconButton(
                tooltip: 'حذف',
                icon: const Icon(Icons.delete),
                onPressed: () => remove(context)),
          ]
        ]),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          Text(job['title'],
              style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          TrustBadge(job['trust']),
          const Divider(height: 32),
          Text('شهر: ${job['city']}'),
          Text('حقوق: ${job['salary']}'),
          Text('ساعت کاری: ${job['hours']}'),
          const SizedBox(height: 16),
          Text(job['description']),
          const SizedBox(height: 24),
          const Text('شماره کارفرما:'),
          SelectableText(job['phone'], textDirection: TextDirection.ltr),
          const SizedBox(height: 12),
          FilledButton.icon(
              onPressed: () => call(context),
              icon: const Icon(Icons.call),
              label: const Text('تماس با کارفرما')),
        ]),
      );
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
    'salary': 'حقوق',
    'hours': 'ساعت کاری',
    'phone': 'شماره کارفرما',
    'description': 'توضیحات کار',
  };
  late final inputs = {
    for (final k in fields.keys)
      k: TextEditingController(text: widget.job?[k] ?? '')
  };
  late int trust = widget.job?['trust'] ?? 1;
  bool busy = false;

  Future<void> save() async {
    final data = <String, dynamic>{
      for (final e in inputs.entries) e.key: e.value.text.trim(),
      'trust': trust,
    };
    if (data['title'] == '' || data['phone'] == '') {
      toast(context, 'عنوان و شماره تماس لازم است');
      return;
    }
    setState(() => busy = true);
    try {
      await Api.save(data, widget.job?['id']);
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
        appBar: AppBar(
            title: Text(widget.job == null ? 'افزودن کار' : 'ویرایش کار')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          for (final f in fields.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: inputs[f.key],
                maxLines: f.key == 'description' ? 5 : 1,
                keyboardType: f.key == 'phone' ? TextInputType.phone : null,
                textDirection: f.key == 'phone' ? TextDirection.ltr : null,
                decoration: InputDecoration(
                    labelText: f.value, border: const OutlineInputBorder()),
              ),
            ),
          const Text('درجه اطمینان'),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: [
              for (final t in trustLabels.entries)
                ButtonSegment(value: t.key, label: Text(t.value))
            ],
            selected: {trust},
            onSelectionChanged: (s) => setState(() => trust = s.first),
          ),
          const SizedBox(height: 24),
          FilledButton(
              onPressed: busy ? null : save, child: const Text('ذخیره')),
        ]),
      );
}
