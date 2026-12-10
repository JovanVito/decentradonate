import 'dart:math';
import 'package:qr/qr.dart';
import 'brand_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'forum_conversations.dart';
import 'main.dart';
import 'impact_theme.dart';

class WalletPage extends StatefulWidget {
  const WalletPage({super.key, this.onTopup});
  final VoidCallback? onTopup;
  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage> {
  int donationLimit = 10;
  late Future<List<dynamic>> f = _load();
  Future<List<dynamic>> _load() => Future.wait([
        sb.rpc('mobile_balance'),
        sb
            .from('mobile_topups')
            .select()
            .order('created_at', ascending: false)
            .limit(10),
        sb
            .from('mobile_donations')
            .select('id, amount, created_at, campaigns:mobile_campaigns(title)')
            .eq('donor_id', sb.auth.currentUser!.id)
            .order('created_at', ascending: false)
            .order('id', ascending: false)
            .limit(donationLimit + 1),
      ]);

  Future<void> topup(int amount) async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => TopupMethodPage(amount: amount)),
    );
    if (mounted && added == true) {
      if (widget.onTopup case final onTopup?) {
        onTopup();
        return;
      }
      setState(() => f = _load());
      toast(context, 'Saldo aplikasi bertambah ${rp(amount)}.');
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<dynamic>>(
        future: f,
        builder: (_, s) {
          if (s.hasError)
            return LoadError(onRetry: () => setState(() => f = _load()));
          if (!s.hasData) return const Center(child: BrandLoading());
          final balance = s.data![0] as num,
              tops = s.data![1] as List,
              dons = s.data![2] as List;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ImpactPanel(
                color: ImpactTheme.mint,
                children: [
                  const Text('Saldo simulasi'),
                  Text(
                    rp(balance),
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              const ListTile(
                leading: Icon(Icons.favorite, color: Colors.pink),
                title: Text('Riwayat donasi'),
              ),
              if (dons.isEmpty)
                const ListTile(title: Text('Belum ada donasi.')),
              for (final d in dons.take(donationLimit))
                ListTile(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (dialog) => AlertDialog(
                      title: const Text('Bukti donasi'),
                      scrollable: true,
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(rp(d['amount']),
                              style: Theme.of(dialog).textTheme.headlineSmall),
                          Text(d['campaigns']?['title'] as String? ??
                              'Kampanye'),
                          const Divider(height: 24),
                          Text(DateFormat('dd/MM/yyyy · HH:mm').format(
                              DateTime.parse(d['created_at']).toLocal())),
                          const SizedBox(height: 12),
                          const Text('Nomor referensi'),
                          SelectableText(d['id'] as String),
                        ],
                      ),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(dialog),
                            child: const Text('Tutup'))
                      ],
                    ),
                  ),
                  dense: true,
                  leading: const Icon(Icons.favorite, color: Colors.pink),
                  title: Text(rp(d['amount'])),
                  subtitle:
                      Text(d['campaigns']?['title'] as String? ?? 'Campaign'),
                  trailing: Text(
                    DateFormat(
                      'dd/MM/yy',
                    ).format(
                        DateTime.parse(d['created_at'] as String).toLocal()),
                  ),
                ),
              if (dons.length > donationLimit)
                TextButton(
                  onPressed: () => setState(() {
                    donationLimit += 10;
                    f = _load();
                  }),
                  child: const Text('Lihat donasi lainnya'),
                ),
              const Divider(height: 32),
              const Text('Langkah 1 dari 3 · Pilih nominal top up'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final a in [10000, 50000, 100000, 500000])
                    ActionChip(
                      label: Text('Top up ${rp(a)}'),
                      onPressed: () => topup(a),
                    ),
                ],
              ),
              const Divider(height: 32),
              const Text(
                'Riwayat Top Up',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              for (final t in tops)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.add_circle, color: Colors.green),
                  title: Text(rp(t['amount'])),
                  subtitle: Text('${t['created_at']}'.substring(0, 16)),
                ),
            ],
          );
        },
      );
}

enum TopupMethod {
  qris('QRIS', Icons.qr_code_2),
  bank('Transfer bank', Icons.account_balance),
  wallet('E-wallet', Icons.account_balance_wallet);

  const TopupMethod(this.label, this.icon);
  final String label;
  final IconData icon;
}

class TopupMethodPage extends StatefulWidget {
  const TopupMethodPage({super.key, required this.amount});

  final int amount;

  @override
  State<TopupMethodPage> createState() => _TopupMethodPageState();
}

class _TopupMethodPageState extends State<TopupMethodPage> {
  TopupMethod? method;
  String? provider;
  bool instructions = false;
  bool submitting = false;
  bool completed = false;
  String? error;
  Timer? ticker;
  final clock = Stopwatch();
  int seconds = 60;
  QrImage? qr;

  void renewQr() {
    qr = QrImage(QrCode.fromData(
      data: 'DECENTRADONATE-DEMO-${Random.secure().nextInt(1 << 30)}',
      errorCorrectLevel: QrErrorCorrectLevel.M,
    ));
    clock
      ..reset()
      ..start();
    seconds = 60;
  }

  void openInstructions() {
    setState(() {
      instructions = true;
      if (method == TopupMethod.qris) renewQr();
    });
    if (method == TopupMethod.qris) {
      ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (submitting || completed) return;
        setState(() {
          seconds = 60 - clock.elapsed.inSeconds;
          if (seconds <= 0) renewQr();
        });
      });
    }
  }

  @override
  void dispose() {
    ticker?.cancel();
    clock.stop();
    super.dispose();
  }

  Future<void> confirm() async {
    if (!instructions || submitting || completed) return;
    if (method == TopupMethod.qris && clock.elapsed.inSeconds >= 60) {
      setState(renewQr);
      return;
    }
    setState(() {
      submitting = true;
      error = null;
    });
    try {
      await sb.rpc('mobile_demo_topup', params: {'p_amount': widget.amount});
      if (!mounted) return;
      ticker?.cancel();
      setState(() {
        submitting = false;
        completed = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        submitting = false;
        error =
            'Konfirmasi saldo gagal diterima. Periksa riwayat dompet sebelum mengulang.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final providers = switch (method) {
      TopupMethod.bank => ['BCA', 'BNI', 'Mandiri', 'BRI'],
      TopupMethod.wallet => ['OVO', 'GoPay', 'DANA', 'ShopeePay'],
      _ => <String>[],
    };
    return PopScope(
      canPop: !submitting && !completed,
      child: Scaffold(
        appBar: AppBar(
            title: Text(instructions ? 'Konfirmasi top up' : 'Metode top up')),
        body: AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          child: submitting
              ? const Center(
                  child: BrandLoading(
                      label: 'Memproses saldo simulasi', size: 120))
              : ListView(
                  key: ValueKey((instructions, completed)),
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
                  children: [
                    Text(
                      completed
                          ? 'Top up berhasil'
                          : instructions
                              ? 'Langkah 3 dari 3'
                              : 'Langkah 2 dari 3',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(rp(widget.amount),
                        style: Theme.of(context).textTheme.headlineMedium),
                    const SizedBox(height: 12),
                    const Text(
                        'Simulasi. Jangan kirim uang. Saldo hanya berlaku di aplikasi.'),
                    const SizedBox(height: 20),
                    if (completed) ...[
                      const Icon(Icons.check_circle,
                          size: 72, color: ImpactTheme.emerald),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: const Text('Kembali ke dompet'),
                      ),
                    ] else if (!instructions) ...[
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final option in TopupMethod.values)
                            ChoiceChip(
                              avatar: Icon(option.icon),
                              label: Text(option.label),
                              selected: method == option,
                              onSelected: (_) => setState(() {
                                method = option;
                                provider = null;
                              }),
                            ),
                        ],
                      ),
                      if (providers.isNotEmpty)
                        DropdownButtonFormField<String>(
                          key: ValueKey(method),
                          initialValue: provider,
                          decoration: const InputDecoration(
                              labelText: 'Pilih penyedia'),
                          items: [
                            for (final item in providers)
                              DropdownMenuItem(
                                value: item,
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 15,
                                      backgroundColor: ImpactTheme.mint,
                                      child: Text(item.substring(0, 1),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold)),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(item),
                                  ],
                                ),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => provider = value),
                        ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed:
                            method == TopupMethod.qris || provider != null
                                ? openInstructions
                                : null,
                        child: const Text('Lanjut ke instruksi'),
                      ),
                    ] else ...[
                      Text(provider ?? method!.label),
                      const Text('Menunggu Pembayaran'),
                      const SizedBox(height: 12),
                      if (qr case final QrImage code) ...[
                        Center(
                            child: Semantics(
                          label: 'Kode QR simulasi',
                          child: CustomPaint(
                              size: const Size.square(180),
                              painter: _DemoQrPainter(code)),
                        )),
                        Text('Kode diperbarui dalam $seconds detik'),
                        BrandProgress(
                            value: (60 - seconds) / 60,
                            label: 'Masa berlaku kode'),
                      ] else
                        Text(
                            'Periksa nominal dan penyedia $provider, lalu konfirmasi pembayaran simulasi.'),
                      const SizedBox(height: 16),
                      if (error != null)
                        Text(error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                      FilledButton(
                        onPressed: error == null ? confirm : null,
                        child: const Text('Konfirmasi pembayaran simulasi'),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class _DemoQrPainter extends CustomPainter {
  const _DemoQrPainter(this.code);
  final QrImage code;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white;
    canvas.drawRect(Offset.zero & size, paint);
    paint.color = Colors.black;
    final unit = (size.shortestSide / (code.moduleCount + 8)).floorToDouble();
    final offset = (size.shortestSide - code.moduleCount * unit) / 2;
    for (var row = 0; row < code.moduleCount; row++) {
      for (var col = 0; col < code.moduleCount; col++) {
        if (code.isDark(row, col)) {
          canvas.drawRect(
              Rect.fromLTWH(
                  offset + col * unit, offset + row * unit, unit, unit),
              paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_DemoQrPainter oldDelegate) => oldDelegate.code != code;
}

class CommunityPage extends StatefulWidget {
  const CommunityPage({super.key, this.loadPosts});

  final Future<List<dynamic>> Function()? loadPosts;

  @override
  State<CommunityPage> createState() => _CommunityPageState();
}

typedef _ForumEntry = ({String author, String text, DateTime time, bool own});

class _CommunityPageState extends State<CommunityPage> {
  static const interval = Duration(milliseconds: 1500);
  static const conversationWindow = 40;

  final ctrl = TextEditingController();
  final conversation = <_ForumEntry>[];
  late Future<List<dynamic>> posts = load();
  Timer? conversationTimer;
  Timer? refreshTimer;
  int nextLine = 0;
  bool sending = false;
  bool refreshing = false;
  ({String id, String content})? pendingPost;

  Future<List<dynamic>> load() =>
      widget.loadPosts?.call() ??
      sb
          .from('mobile_posts')
          .select(
              'id, user_id, content, created_at, profiles:mobile_profiles(name)')
          .order('created_at', ascending: false)
          .limit(50);

  void addLine(DateTime time) {
    final line = forumConversation[nextLine];
    nextLine = (nextLine + 1) % forumConversation.length;
    conversation
        .add((author: line.author, text: line.text, time: time, own: false));
    if (conversation.length > conversationWindow) conversation.removeAt(0);
  }

  Future<void> refresh() async {
    if (refreshing || sending) return;
    refreshing = true;
    try {
      final rows = await load();
      if (mounted && !sending) setState(() => posts = Future.value(rows));
    } catch (_) {
      // Keep the visible messages while a background refresh is unavailable.
    } finally {
      refreshing = false;
    }
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    for (var i = 3; i > 0; i--) {
      addLine(now.subtract(interval * i));
    }
    conversationTimer = Timer.periodic(interval, (_) {
      setState(() => addLine(DateTime.now()));
    });
    refreshTimer = Timer.periodic(
        const Duration(seconds: 12), (_) => unawaited(refresh()));
  }

  @override
  void dispose() {
    conversationTimer?.cancel();
    refreshTimer?.cancel();
    ctrl.dispose();
    super.dispose();
  }

  Future<void> send() async {
    final content = ctrl.text.trim();
    if (sending || content.isEmpty) return;
    final user = sb.auth.currentUser;
    if (user == null) {
      toast(context, 'Masuk kembali untuk mengirim kiriman.');
      return;
    }
    final request = pendingPost?.content == content
        ? pendingPost!
        : (id: const Uuid().v4(), content: content);
    pendingPost = request;
    setState(() => sending = true);
    try {
      try {
        await sb
            .from('mobile_posts')
            .insert({
              'id': request.id,
              'user_id': user.id,
              'content': content,
            })
            .select('id')
            .single();
      } catch (_) {
        // A lost response can happen after the insert has committed.
        final saved = await sb
            .from('mobile_posts')
            .select('id')
            .eq('id', request.id)
            .eq('user_id', user.id)
            .maybeSingle();
        if (saved == null) rethrow;
      }
      pendingPost = null;
      if (!mounted) return;
      if (ctrl.text.trim() == content) ctrl.clear();
      setState(() => posts = load());
    } on PostgrestException catch (error) {
      if (!mounted) return;
      toast(
        context,
        error.code == '42501'
            ? 'Sesi tidak memiliki akses untuk mengirim kiriman. Masuk kembali.'
            : 'Kiriman belum terkonfirmasi. Ketuk Kirim untuk memeriksa ulang.',
      );
    } catch (_) {
      if (mounted) {
        toast(context,
            'Kiriman belum terkonfirmasi. Ketuk Kirim untuk memeriksa ulang.');
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Expanded(
            child: FutureBuilder<List<dynamic>>(
              future: posts,
              builder: (context, snapshot) {
                final ownId =
                    widget.loadPosts == null ? sb.auth.currentUser?.id : null;
                final entries = <_ForumEntry>[
                  ...conversation,
                  for (final row in snapshot.data ?? const [])
                    (
                      author: row['profiles']?['name'] as String? ?? 'Anonim',
                      text: row['content'] as String,
                      time: DateTime.tryParse(
                              row['created_at'] as String? ?? '') ??
                          DateTime.utc(1970),
                      own: ownId != null && row['user_id'] == ownId,
                    ),
                ]..sort((a, b) => b.time.compareTo(a.time));
                return Column(
                  children: [
                    if (snapshot.hasError)
                      LoadError(onRetry: () => setState(() => posts = load())),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: refresh,
                        child: ListView.builder(
                          reverse: true,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(12),
                          itemCount: entries.length,
                          itemBuilder: (context, index) {
                            final entry = entries[index];
                            return _ForumMessage(entry: entry);
                          },
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                      child: TextField(
                    controller: ctrl,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 2000,
                    decoration: const InputDecoration(
                        labelText: 'Tulis di forum', counterText: ''),
                  )),
                  IconButton(
                      tooltip: 'Kirim',
                      onPressed: sending ? null : send,
                      icon: const Icon(Icons.send)),
                ],
              ),
            ),
          ),
        ],
      );
}

class _ForumMessage extends StatelessWidget {
  const _ForumMessage({required this.entry});

  final _ForumEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final initials = entry.author
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part.characters.first)
        .join();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment:
            entry.own ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!entry.own) ...[
            CircleAvatar(
                radius: 17, child: Text(initials.isEmpty ? '?' : initials)),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 340),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: entry.own
                    ? theme.colorScheme.primaryContainer
                    : theme.colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.own ? 'Kamu' : entry.author,
                      style: theme.textTheme.labelLarge),
                  const SizedBox(height: 2),
                  Text(entry.text),
                  const SizedBox(height: 4),
                  Text(DateFormat('HH:mm').format(entry.time.toLocal()),
                      style: theme.textTheme.labelSmall),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
