import 'dart:math';
import 'package:qr/qr.dart';
import 'brand_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'forum_conversations.dart';
import 'main.dart';
import 'impact_theme.dart';

Future<List<Map<String, dynamic>>> _loadDonations(int limit) => sb
    .from('mobile_donations')
    .select('id, amount, created_at, campaigns:mobile_campaigns(title)')
    .eq('donor_id', sb.auth.currentUser!.id)
    .order('created_at', ascending: false)
    .order('id', ascending: false)
    .limit(limit);

String _campaignTitle(Map<String, dynamic> donation) =>
    donation['campaigns']?['title'] as String? ?? 'Kampanye';

DateTime _transactionTime(Map<String, dynamic> row) =>
    DateTime.parse(row['created_at'] as String).toLocal();

void _showDonationReceipt(BuildContext context, Map<String, dynamic> donation) {
  showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Bukti donasi'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(rp(donation['amount']),
              style: Theme.of(dialog).textTheme.headlineSmall),
          Text(_campaignTitle(donation)),
          const Divider(height: 24),
          Text(DateFormat('dd/MM/yyyy · HH:mm')
              .format(_transactionTime(donation))),
          const SizedBox(height: 12),
          const Text('Nomor referensi'),
          SelectableText(donation['id'] as String),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dialog), child: const Text('Tutup')),
      ],
    ),
  );
}

class DonationHistoryPage extends StatefulWidget {
  const DonationHistoryPage({super.key});

  @override
  State<DonationHistoryPage> createState() => _DonationHistoryPageState();
}

class _DonationHistoryPageState extends State<DonationHistoryPage> {
  int limit = 20;
  late Future<List<Map<String, dynamic>>> donations = _loadDonations(limit + 1);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Riwayat donasi')),
        body: FutureBuilder(
          future: donations,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return LoadError(
                  onRetry: () =>
                      setState(() => donations = _loadDonations(limit + 1)));
            }
            if (!snapshot.hasData) return const Center(child: BrandLoading());
            final rows = snapshot.requireData;
            if (rows.isEmpty)
              return const Center(child: Text('Belum ada donasi.'));
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final row in rows.take(limit))
                  ListTile(
                    leading: const Icon(Icons.favorite_outline),
                    title: Text(_campaignTitle(row)),
                    subtitle: Text(DateFormat('dd/MM/yyyy · HH:mm')
                        .format(_transactionTime(row))),
                    trailing: Text(rp(row['amount'])),
                    onTap: () => _showDonationReceipt(context, row),
                  ),
                if (rows.length > limit)
                  TextButton(
                    onPressed: () => setState(() {
                      limit += 20;
                      donations = _loadDonations(limit + 1);
                    }),
                    child: const Text('Lihat donasi lainnya'),
                  ),
              ],
            );
          },
        ),
      );
}

typedef _LedgerEntry = ({Map<String, dynamic> row, bool incoming});

class WalletPage extends StatefulWidget {
  const WalletPage({super.key});

  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage> {
  int limit = 20;
  late Future<(num, List<_LedgerEntry>)> wallet = _load();

  Future<(num, List<_LedgerEntry>)> _load() async {
    final userId = sb.auth.currentUser!.id;
    final count = limit + 1;
    final (balance, deposits, donations) = await (
      sb.rpc<num>('mobile_balance').then((balance) => balance),
      sb
          .from('mobile_topups')
          .select('id, amount, created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .limit(count)
          .then((rows) => rows),
      _loadDonations(count),
    ).wait;
    final ledger = <_LedgerEntry>[
      for (final row in deposits) (row: row, incoming: true),
      for (final row in donations) (row: row, incoming: false),
    ]..sort((a, b) {
        final order =
            _transactionTime(b.row).compareTo(_transactionTime(a.row));
        return order != 0
            ? order
            : (b.row['id'] as String).compareTo(a.row['id'] as String);
      });
    return (balance, ledger);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: wallet,
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return LoadError(onRetry: () => setState(() => wallet = _load()));
          if (!snapshot.hasData) return const Center(child: BrandLoading());
          final (balance, ledger) = snapshot.requireData;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ImpactPanel(
                color: ImpactTheme.mint,
                children: [
                  const Text('Saldo dompet'),
                  Text(rp(balance),
                      style: Theme.of(context).textTheme.headlineSmall),
                ],
              ),
              const SizedBox(height: 16),
              Text('Riwayat transaksi',
                  style: Theme.of(context).textTheme.titleLarge),
              if (ledger.isEmpty)
                const ListTile(title: Text('Belum ada transaksi.')),
              for (final item in ledger.take(limit))
                ListTile(
                  leading:
                      Icon(item.incoming ? Icons.south_west : Icons.north_east),
                  title:
                      Text(item.incoming ? 'Top up' : _campaignTitle(item.row)),
                  subtitle: Text(
                      '${item.incoming ? 'Masuk' : 'Keluar'} · ${DateFormat('dd/MM/yyyy · HH:mm').format(_transactionTime(item.row))}'),
                  trailing: Text(
                      '${item.incoming ? '+' : '−'}${rp(item.row['amount'])}'),
                  onTap: item.incoming
                      ? null
                      : () => _showDonationReceipt(context, item.row),
                ),
              if (ledger.length > limit)
                TextButton(
                  onPressed: () => setState(() {
                    limit += 20;
                    wallet = _load();
                  }),
                  child: const Text('Lihat transaksi lainnya'),
                ),
            ],
          );
        },
      );
}

class TopupPage extends StatelessWidget {
  const TopupPage({super.key});

  static Future<bool?> open(BuildContext context) =>
      Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const TopupPage()),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Top up')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            ImpactPanel(
              color: ImpactTheme.mint,
              children: [
                Text('Pilih nominal top up',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text(
                    'Saldo hanya berlaku di DecentraDonate. Tidak perlu transfer uang.'),
              ],
            ),
            const SizedBox(height: 16),
            for (final amount in [10000, 50000, 100000, 500000])
              ListTile(
                title: Text(rp(amount)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final added = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                        builder: (_) => TopupMethodPage(amount: amount)),
                  );
                  if (context.mounted && added == true)
                    Navigator.of(context).pop(true);
                },
              ),
          ],
        ),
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
      data: 'DECENTRADONATE-CREDIT-${Random.secure().nextInt(1 << 30)}',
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
                  child: BrandLoading(label: 'Memproses top up', size: 120))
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
                        'Saldo hanya berlaku di DecentraDonate. Tidak perlu transfer uang.'),
                    const SizedBox(height: 20),
                    if (completed) ...[
                      const Icon(Icons.check_circle,
                          size: 72, color: ImpactTheme.emerald),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: const Text('Selesai'),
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
                      const Text('Menunggu konfirmasi top up'),
                      const SizedBox(height: 12),
                      if (qr case final QrImage code) ...[
                        Center(
                            child: Semantics(
                          label: 'Kode QR referensi top up',
                          child: CustomPaint(
                              size: const Size.square(180),
                              painter: _CreditQrPainter(code)),
                        )),
                        Text('Kode diperbarui dalam $seconds detik'),
                        BrandProgress(
                            value: (60 - seconds) / 60,
                            label: 'Masa berlaku kode'),
                      ] else
                        Text(
                            'Periksa nominal dan pilihan $provider, lalu konfirmasi top up.'),
                      const SizedBox(height: 16),
                      if (error != null)
                        Text(error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                      FilledButton(
                        onPressed: error == null ? confirm : null,
                        child: const Text('Konfirmasi top up'),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class _CreditQrPainter extends CustomPainter {
  const _CreditQrPainter(this.code);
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
  bool shouldRepaint(_CreditQrPainter oldDelegate) => oldDelegate.code != code;
}

typedef _ForumEntry = ({String author, String text, DateTime time, bool own});

class CommunitySession extends ChangeNotifier {
  static const interval = Duration(milliseconds: 1500);
  static const _messageLimit = 50;
  final _entries = <_ForumEntry>[];
  Timer? _timer;
  int _nextLine = 0;

  void start() {
    _timer ??= Timer.periodic(interval, (_) {
      final line = forumConversation[_nextLine];
      _nextLine = (_nextLine + 1) % forumConversation.length;
      _append(author: line.author, text: line.text, own: false);
    });
  }

  void send(String text) => _append(author: '', text: text, own: true);

  void _append({
    required String author,
    required String text,
    required bool own,
  }) {
    _entries.add((author: author, text: text, time: DateTime.now(), own: own));
    if (_entries.length > _messageLimit) _entries.removeAt(0);
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class CommunityPage extends StatefulWidget {
  const CommunityPage({super.key, required this.session});

  final CommunitySession session;

  @override
  State<CommunityPage> createState() => _CommunityPageState();
}

class _CommunityPageState extends State<CommunityPage> {
  final ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.session.start();
  }

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  void send() {
    final message = ctrl.text.trim();
    if (message.isEmpty) return;
    widget.session.send(message);
    ctrl.clear();
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text('Pesan hanya tampil di sesi ini.'),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.session,
              builder: (context, _) {
                final entries = widget.session._entries;
                if (entries.isEmpty) {
                  return const Center(child: Text('Belum ada pesan.'));
                }
                return ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: entries.length,
                  itemBuilder: (context, index) =>
                      _ForumMessage(entry: entries[entries.length - 1 - index]),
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
                        labelText: 'Tulis di forum',
                        counterText: '',
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Kirim',
                    onPressed: send,
                    icon: const Icon(Icons.send),
                  ),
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
