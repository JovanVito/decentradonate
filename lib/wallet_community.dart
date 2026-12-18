import 'brand_motion.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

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

class TopupPage extends StatefulWidget {
  const TopupPage({super.key});

  static Future<bool?> open(BuildContext context) =>
      Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => const TopupPage()),
      );

  @override
  State<TopupPage> createState() => _TopupPageState();
}

class _TopupPageState extends State<TopupPage> {
  late var orders = loadOrders();

  Future<List<Map<String, dynamic>>> loadOrders() => sb
      .from('mobile_topup_orders')
      .select('id, amount, status, checkout_url')
      .eq('user_id', sb.auth.currentUser!.id)
      .eq('status', 'pending')
      .order('created_at', ascending: false)
      .limit(20);

  Future<void> openPayment(int amount, {Map<String, dynamic>? order}) async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
          builder: (_) => MidtransTopupPage(amount: amount, order: order)),
    );
    if (!mounted) return;
    if (added == true) {
      Navigator.pop(context, true);
    } else {
      setState(() => orders = loadOrders());
    }
  }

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
                    'Pembayaran uji Midtrans Sandbox. Saldo berlaku di DecentraDonate.'),
              ],
            ),
            const SizedBox(height: 16),
            for (final amount in [10000, 50000, 100000, 500000])
              ListTile(
                title: Text(rp(amount)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openPayment(amount),
              ),
            FutureBuilder(
              future: orders,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () => setState(() => orders = loadOrders()),
                    child: const Text('Muat ulang top up tertunda'),
                  );
                }
                final pending = snapshot.data ?? const <Map<String, dynamic>>[];
                if (pending.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Divider(),
                    const Text('Top up tertunda'),
                    for (final order in pending)
                      ListTile(
                        title: Text(rp(order['amount'])),
                        subtitle: Text(order['id'] as String),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () =>
                            openPayment(order['amount'] as int, order: order),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      );
}

class MidtransTopupPage extends StatefulWidget {
  const MidtransTopupPage({super.key, required this.amount, this.order});

  final int amount;
  final Map<String, dynamic>? order;

  @override
  State<MidtransTopupPage> createState() => _MidtransTopupPageState();
}

class _MidtransTopupPageState extends State<MidtransTopupPage>
    with WidgetsBindingObserver {
  bool waitingForCheckout = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && waitingForCheckout) {
      waitingForCheckout = false;
      if (order?['status'] == 'pending') unawaited(updateOrder());
    }
  }
  late var order = widget.order;
  bool busy = false;
  String? message;

  Future<void> updateOrder() async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final previous = order;
      final result = await sb.functions.invoke('midtrans-topup',
          body: previous == null
              ? {'action': 'create', 'amount': widget.amount}
              : {'action': 'check', 'id': previous['id']});
      final updated = (result.data as Map)['order'] as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        order = updated;
        if (previous != null && updated['status'] == 'pending') {
          message =
              'Pembayaran belum terkonfirmasi. Periksa kembali setelah menyelesaikan pembayaran uji.';
        }
      });
    } on FunctionException catch (error) {
      if (!mounted) return;
      final details = error.details;
      setState(() => message = details is Map && details['error'] is String
          ? details['error'] as String
          : 'Layanan Midtrans belum dapat diakses.');
    } catch (_) {
      if (mounted)
        setState(() => message = 'Top up belum bisa diproses. Coba lagi.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openCheckout() async {
    waitingForCheckout = true;
    final uri = Uri.tryParse(order?['checkout_url'] as String? ?? '');
    try {
      if (uri != null &&
          uri.scheme == 'https' &&
          uri.host == 'app.sandbox.midtrans.com' &&
          await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Show the same fallback for an unavailable browser or invalid link.
    }
    waitingForCheckout = false;
    if (mounted)
      setState(() => message = 'Halaman Midtrans tidak dapat dibuka.');
  }

  @override
  Widget build(BuildContext context) {
    final status = order?['status'];
    return PopScope(
      canPop: !busy && status != 'credited',
      child: Scaffold(
        appBar: AppBar(title: const Text('Pembayaran Midtrans')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(rp(widget.amount),
                style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 12),
            const Text(
                'Midtrans Sandbox menggunakan pembayaran uji tanpa transfer uang sungguhan.'),
            const SizedBox(height: 20),
            if (status == 'credited') ...[
              const Text('Top up berhasil. Saldo sudah bertambah.'),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Selesai')),
            ] else if (status == 'failed')
              const Text(
                  'Pembayaran kedaluwarsa atau dibatalkan. Kembali untuk membuat top up baru.')
            else if (order != null) ...[
              Text('Referensi: ${order!['id']}'),
              const SizedBox(height: 12),
              FilledButton(
                  onPressed: busy ? null : openCheckout,
                  child: const Text('Buka checkout Midtrans')),
              OutlinedButton(
                  onPressed: busy ? null : updateOrder,
                  child: const Text('Cek status pembayaran')),
            ] else
              FilledButton(
                  onPressed: busy ? null : updateOrder,
                  child: const Text('Buat pembayaran uji')),
            if (busy)
              const Center(child: BrandLoading(label: 'Memeriksa Midtrans')),
            if (message != null) Text(message!),
          ],
        ),
      ),
    );
  }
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
