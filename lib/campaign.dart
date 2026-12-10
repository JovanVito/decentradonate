import 'dart:async';
import 'brand_motion.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'campaign_ai_draft.dart';
import 'main.dart';
import 'donation_amount.dart';
import 'impact_theme.dart';
import 'wallet_community.dart';

const _campaignCoverBucket = 'mobile-campaign-covers';
const _maxCampaignCoverBytes = 5 * 1024 * 1024;

typedef _PickedCampaignCover = ({
  Uint8List bytes,
  String mime,
  String extension
});

Future<_PickedCampaignCover?> _pickCampaignCover() async {
  final photo = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 1600,
    maxHeight: 1600,
    imageQuality: 85,
  );
  if (photo == null) return null;
  final extension = photo.name.toLowerCase().split('.').last;
  final mime = switch (extension) {
    'jpeg' || 'jpg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => null,
  };
  if (mime == null || await photo.length() > _maxCampaignCoverBytes) {
    throw const FormatException(
        'Pilih foto JPG, PNG, atau WebP berukuran maksimal 5 MB.');
  }
  final bytes = await photo.readAsBytes();
  if (bytes.isEmpty)
    throw const FormatException('Foto kosong. Pilih foto lain.');
  return (bytes: bytes, mime: mime, extension: extension);
}

String _newCampaignCoverPath(String extension) =>
    '${sb.auth.currentUser!.id}/${DateTime.now().microsecondsSinceEpoch}.$extension';

Future<void> _removeUnattachedCampaignCover(String path) async {
  try {
    await sb.storage.from(_campaignCoverBucket).remove([path]);
  } catch (_) {
    // Cleanup can be retried without affecting a published campaign.
  }
}

Future<List<Map<String, dynamic>>> _withCampaignCovers(
    List<Map<String, dynamic>> campaigns) async {
  final paths = campaigns
      .map((campaign) => campaign['cover_object_path'])
      .whereType<String>()
      .toList();
  if (paths.isEmpty) return campaigns;
  try {
    final links = await sb.storage
        .from(_campaignCoverBucket)
        .createSignedUrlsResult(paths, 3600);
    final urls = {
      for (final link in links.whereType<SignedUrlSuccess>())
        link.path: link.signedUrl,
    };
    return [
      for (final campaign in campaigns)
        {...campaign, 'cover_url': urls[campaign['cover_object_path']]},
    ];
  } on StorageException {
    return campaigns;
  }
}

class CampaignList extends StatefulWidget {
  const CampaignList({
    super.key,
    this.fundraising = false,
    this.onDonation,
    this.openWallet,
  });

  final bool fundraising;
  final VoidCallback? onDonation;
  final VoidCallback? openWallet;

  @override
  State<CampaignList> createState() => _CampaignListState();
}

enum _CampaignFilter { all, active, history, owned }

class _CampaignListState extends State<CampaignList> {
  _CampaignFilter filter = _CampaignFilter.all;
  String search = '';
  late Future<List<Map<String, dynamic>>> campaigns = loadCampaigns();
  late Future<num> balance = loadBalance();

  late final Timer campaignUpdates;
  bool refreshing = false;

  @override
  void initState() {
    super.initState();
    campaignUpdates = Timer.periodic(const Duration(seconds: 15), (_) {
      if (ModalRoute.of(context)?.isCurrent == true) refresh();
    });
  }

  @override
  void dispose() {
    campaignUpdates.cancel();
    super.dispose();
  }

  Future<num> loadBalance() async => await sb.rpc('mobile_balance') as num;

  Future<List<Map<String, dynamic>>> loadCampaigns() async {
    final rows = await sb
        .from('mobile_campaigns')
        .select()
        .order('created_at', ascending: false);
    return _withCampaignCovers(rows);
  }

  Future<void> refresh() async {
    if (refreshing) return;
    refreshing = true;
    setState(() {
      campaigns = loadCampaigns();
      balance = loadBalance();
    });
    try {
      await Future.wait<Object>([campaigns, balance]);
    } on Exception {
      // The two panels display their own retry actions.
    } finally {
      refreshing = false;
    }
  }

  Future<void> openCampaign(String id) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampaignDetail(id: id, onDonation: widget.onDonation),
      ),
    );
    if (mounted) await refresh();
  }

  Future<void> createCampaign() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const CreateCampaign()));
    if (mounted) await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeFilter = !widget.fundraising && filter == _CampaignFilter.owned
        ? _CampaignFilter.all
        : filter;
    final user = sb.auth.currentUser?.id;
    return RefreshIndicator(
      onRefresh: refresh,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
            children: [
              Card(
                color: ImpactTheme.mint,
                child: ListTile(
                  title: const Text('Saldo simulasi'),
                  subtitle: FutureBuilder<num>(
                    future: balance,
                    builder: (_, snapshot) {
                      if (snapshot.hasError) {
                        return TextButton(
                            onPressed: () =>
                                setState(() => balance = loadBalance()),
                            child: const Text('Muat ulang saldo'));
                      }
                      return Text(
                          snapshot.hasData
                              ? rp(snapshot.requireData)
                              : 'Memuat…',
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold));
                    },
                  ),
                  trailing: widget.openWallet == null
                      ? null
                      : TextButton.icon(
                          onPressed: widget.openWallet,
                          icon: const Icon(Icons.add),
                          label: const Text('Top up'),
                        ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                activeFilter == _CampaignFilter.owned
                    ? 'Kampanye saya'
                    : 'Jelajahi kampanye',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              if (widget.fundraising) ...[
                OutlinedButton.icon(
                  onPressed: createCampaign,
                  icon: const Icon(Icons.add),
                  label: const Text('Buat kampanye'),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Cari kampanye',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) =>
                    setState(() => search = value.trim().toLowerCase()),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final (item, label) in [
                    (_CampaignFilter.all, 'Semua aktif'),
                    (_CampaignFilter.history, 'Riwayat'),
                    if (widget.fundraising)
                      (_CampaignFilter.owned, 'Kampanye saya'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: item == activeFilter,
                      onSelected: (_) => setState(() => filter = item),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: campaigns,
                builder: (_, snapshot) {
                  if (snapshot.hasError) {
                    return LoadError(
                      onRetry: () =>
                          setState(() => campaigns = loadCampaigns()),
                    );
                  }
                  if (!snapshot.hasData)
                    return const Center(child: BrandLoading());
                  final rows = snapshot.requireData.where((row) {
                    final matchingFilter = switch (activeFilter) {
                      _CampaignFilter.all =>
                        row['status'] == 'active' && !_targetReached(row),
                      _CampaignFilter.active =>
                        row['status'] == 'active' && !_targetReached(row),
                      _CampaignFilter.history =>
                        _targetReached(row) || row['status'] == 'ended',
                      _CampaignFilter.owned =>
                        user != null && row['owner_id'] == user,
                    };
                    return matchingFilter &&
                        '${row['title']} ${row['goal'] ?? ''}'
                            .toLowerCase()
                            .contains(search);
                  }).toList();
                  if (rows.isEmpty) {
                    return const ImpactPanel(
                      children: [Text('Tidak ada kampanye yang cocok.')],
                    );
                  }
                  return Column(
                    children: [
                      if (activeFilter == _CampaignFilter.all && search.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: _CampaignTile(
                            row: rows.first,
                            featured: true,
                            onOpen: () =>
                                openCampaign(rows.first['id'] as String),
                          ),
                        ),
                      for (final row in rows.skip(
                          activeFilter == _CampaignFilter.all && search.isEmpty
                              ? 1
                              : 0))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _CampaignTile(
                            row: row,
                            onOpen: () => openCampaign(row['id'] as String),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

bool _targetReached(Map<dynamic, dynamic> row) =>
    (row['target'] as num) > 0 &&
    (row['collected'] as num) >= (row['target'] as num);

class _CampaignTile extends StatelessWidget {
  const _CampaignTile(
      {required this.row, required this.onOpen, this.featured = false});
  final bool featured;
  final Map<String, dynamic> row;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ended = row['status'] == 'ended';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
          onTap: onOpen,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CampaignCover(
                assetId: row['cover_photo'] as int?,
                url: row['cover_url'] as String?,
                height: featured ? 240 : 164,
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      featured
                          ? 'Kampanye unggulan'
                          : _targetReached(row)
                              ? 'Target berhasil tercapai'
                              : ended
                                  ? 'Selesai'
                                  : 'Penggalangan aktif',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: ImpactTheme.emerald,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      row['title'] as String,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (row['goal'] case final String goal) ...[
                      const SizedBox(height: 4),
                      Text(goal, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ],
                    const SizedBox(height: 12),
                    Text('${rp(row['collected'])} dari ${rp(row['target'])}'),
                    const SizedBox(height: 8),
                    ImpactProgress(
                      collected: row['collected'] as num,
                      target: row['target'] as num,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: onOpen,
                      icon: const Icon(Icons.arrow_forward),
                      label: const Text('Lihat kampanye'),
                    ),
                  ],
                ),
              ),
            ],
          )),
    );
  }
}

class _CampaignCover extends StatelessWidget {
  const _CampaignCover({this.assetId, this.url, required this.height});

  final int? assetId;
  final String? url;
  final double height;

  @override
  Widget build(BuildContext context) {
    final link = url;
    final bundledPhoto = assetId;
    final ImageProvider photo;
    if (link != null) {
      photo = NetworkImage(link);
    } else if (bundledPhoto != null) {
      photo = AssetImage('assets/campaigns/$bundledPhoto.jpg');
    } else {
      return const SizedBox.shrink();
    }
    return Image(
      image: photo,
      height: height,
      width: double.infinity,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
    );
  }
}

class CreateCampaign extends StatefulWidget {
  const CreateCampaign({super.key, this.generateDraft});

  final CampaignDraftGenerator? generateDraft;

  @override
  State<CreateCampaign> createState() => _CreateCampaignState();
}

class _CreateCampaignState extends State<CreateCampaign> {
  final title = TextEditingController(),
      desc = TextEditingController(),
      target = TextEditingController();
  final rows = <List<TextEditingController>>[
    [TextEditingController(), TextEditingController()],
  ];
  bool saving = false;
  bool pickingPhoto = false;
  Uint8List? coverBytes;
  String? coverMime;
  String? coverPath;
  bool coverUploaded = false;

  void removeCover() {
    final draft = coverUploaded ? coverPath : null;
    setState(() {
      coverBytes = null;
      coverMime = null;
      coverPath = null;
      coverUploaded = false;
    });
    if (draft != null) _removeUnattachedCampaignCover(draft);
  }

  Future<void> chooseCover() async {
    if (pickingPhoto || saving) return;
    setState(() => pickingPhoto = true);
    try {
      final photo = await _pickCampaignCover();
      if (!mounted || photo == null) return;
      final oldDraft = coverUploaded ? coverPath : null;
      setState(() {
        coverBytes = photo.bytes;
        coverMime = photo.mime;
        coverPath = _newCampaignCoverPath(photo.extension);
        coverUploaded = false;
      });
      if (oldDraft != null) await _removeUnattachedCampaignCover(oldDraft);
    } on FormatException catch (error) {
      if (mounted) toast(context, error.message);
    } catch (_) {
      if (mounted) toast(context, 'Foto gagal dibuka. Pilih foto lain.');
    } finally {
      if (mounted) setState(() => pickingPhoto = false);
    }
  }

  void _disposeAllocationRows(List<List<TextEditingController>> targetRows) {
    for (final row in targetRows) {
      for (final controller in row) {
        controller.dispose();
      }
    }
  }

  void _applyAiDraft(CampaignDraft draft) {
    final oldRows = List<List<TextEditingController>>.from(rows);
    setState(() {
      title.text = draft.title;
      desc.text = draft.description;
      target.text = '${draft.target}';
      rows
        ..clear()
        ..addAll([
          for (final item in draft.allocations)
            [
              TextEditingController(text: item.label),
              TextEditingController(text: '${item.amount}'),
            ],
        ]);
    });
    _disposeAllocationRows(oldRows);
    toast(context, 'Draf kampanye dari AI diterapkan.');
  }

  @override
  void dispose() {
    title.dispose();
    desc.dispose();
    target.dispose();
    _disposeAllocationRows(rows);
    super.dispose();
  }

  Future<void> save() async {
    if (saving || pickingPhoto) return;
    final t = int.tryParse(target.text) ?? 0;
    final allocs = [
      for (final r in rows)
        if (r[0].text.isNotEmpty)
          {'label': r[0].text, 'amount': int.tryParse(r[1].text) ?? 0},
    ];
    final sum = allocs.fold<int>(0, (a, b) => a + (b['amount'] as int));
    if (t <= 0 || title.text.isEmpty)
      return toast(context, 'Judul dan target wajib diisi');
    if (sum != t)
      return toast(
        context,
        'Total alokasi (${rp(sum)}) harus sama dengan target (${rp(t)})',
      );
    final campaignTitle = title.text.trim();
    final description = desc.text.trim();
    final path = coverPath;
    setState(() => saving = true);
    try {
      if (path != null && !coverUploaded) {
        await sb.storage.from(_campaignCoverBucket).uploadBinary(
              path,
              coverBytes!,
              fileOptions: FileOptions(contentType: coverMime),
            );
        coverUploaded = true;
      }
      await sb.rpc(
        'mobile_publish_campaign',
        params: {
          'p_title': campaignTitle,
          'p_description': description,
          'p_target': t,
          'p_allocations': allocs,
          'p_cover_path': path,
        },
      );
      if (mounted) Navigator.pop(context);
    } on StorageException {
      if (mounted)
        toast(
          context,
          'Foto gagal diunggah. Periksa koneksi atau pilih foto lain.',
        );
    } catch (_) {
      if (mounted)
        toast(
          context,
          'Campaign gagal diterbitkan. Periksa isian dan coba lagi.',
        );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !saving,
        child: Scaffold(
          appBar: AppBar(title: const Text('Buat Campaign')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
            children: [
              if (coverBytes case final Uint8List bytes)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    bytes,
                    height: 170,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    semanticLabel: 'Pratinjau foto campaign',
                  ),
                ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: saving || pickingPhoto ? null : chooseCover,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(
                      coverBytes == null ? 'Pilih foto campaign' : 'Ganti foto',
                    ),
                  ),
                  if (coverBytes != null)
                    TextButton(
                      onPressed: saving || pickingPhoto ? null : removeCover,
                      child: const Text('Hapus foto'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              CampaignAiDraftCard(
                readTargetRp: () => int.tryParse(target.text.trim()),
                onApplyDraft: _applyAiDraft,
                generateDraft: widget.generateDraft,
                disabled: saving || pickingPhoto,
              ),
              const SizedBox(height: 12),
              ImpactPanel(
                children: [
                  Text(
                    'Detail kampanye',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: title,
                    decoration: const InputDecoration(labelText: 'Judul'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: desc,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Deskripsi'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: target,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Target dana (Rp)',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                'Rencana Alokasi Dana (terlihat publik)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              for (final r in rows)
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: r[0],
                        decoration:
                            const InputDecoration(labelText: 'Peruntukan'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: r[1],
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Rp'),
                      ),
                    ),
                  ],
                ),
              TextButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Tambah pos'),
                onPressed: () => setState(
                  () => rows
                      .add([TextEditingController(), TextEditingController()]),
                ),
              ),
              const SizedBox(height: 12),
              const ImpactPanel(
                color: ImpactTheme.mint,
                children: [
                  Text(
                    'Pelaporan penyelesaian',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Setelah kampanye diakhiri, unggah foto penyaluran dari kamera bersama lokasi GPS melalui halaman detail.',
                  ),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: saving || pickingPhoto ? null : save,
                child: Text(saving ? 'Menerbitkan…' : 'Terbitkan kampanye'),
              ),
            ],
          ),
        ),
      );
}

class CampaignDetail extends StatefulWidget {
  final String id;
  final VoidCallback? onDonation;
  const CampaignDetail({super.key, required this.id, this.onDonation});
  @override
  State<CampaignDetail> createState() => _CampaignDetailState();
}

class _CampaignDetailState extends State<CampaignDetail> {
  bool donating = false;
  final donationPrefs = SharedPreferencesAsync();
  String get pendingDonationKey =>
      'pending_donation_${sb.auth.currentUser?.id}_${widget.id}';
  late Future<List<String>?> pendingDonation =
      donationPrefs.getStringList(pendingDonationKey);

  Future<void> clearPendingDonation(String key) async {
    try {
      await donationPrefs.remove(key);
    } catch (_) {
      // A retained marker allows the same request to be replayed.
    }
  }

  bool uploadingCover = false;
  bool endingCampaign = false;
  late Future<List<dynamic>> f = _load();
  Future<List<dynamic>> _load() => Future.wait([
        _loadCampaign(),
        sb.from('mobile_allocations').select().eq('campaign_id', widget.id),
        _loadProofs(),
        sb
            .from('mobile_donations')
            .select('amount, created_at, profiles:mobile_profiles(name)')
            .eq('campaign_id', widget.id)
            .order('created_at', ascending: false),
      ]);
  Future<Map<String, dynamic>> _loadCampaign() async {
    final campaign =
        await sb.from('mobile_campaigns').select().eq('id', widget.id).single();
    return (await _withCampaignCovers([campaign])).single;
  }

  Future<List<Map<String, dynamic>>> _loadProofs() async {
    final rows = await sb
        .from('mobile_proofs')
        .select()
        .eq('campaign_id', widget.id)
        .order('created_at');
    return Future.wait(
      rows.map(
        (row) async => {
          ...row,
          'signed_url': await sb.storage
              .from('mobile-proofs')
              .createSignedUrl(row['image_url'] as String, 3600),
        },
      ),
    );
  }

  void reload() {
    if (mounted) setState(() => f = _load());
  }

  Future<void> changeCover() async {
    if (uploadingCover) return;
    setState(() => uploadingCover = true);
    String? draft;
    try {
      final photo = await _pickCampaignCover();
      if (!mounted || photo == null) return;
      draft = _newCampaignCoverPath(photo.extension);
      await sb.storage.from(_campaignCoverBucket).uploadBinary(
            draft,
            photo.bytes,
            fileOptions: FileOptions(contentType: photo.mime),
          );
      final previous = await sb.rpc<String?>(
        'mobile_replace_campaign_cover',
        params: {'p_campaign': widget.id, 'p_cover_path': draft},
      );
      draft = null;
      if (previous != null) await _removeUnattachedCampaignCover(previous);
      if (!mounted) return;
      reload();
      toast(context, 'Foto campaign tersimpan.');
    } on FormatException catch (error) {
      if (mounted) toast(context, error.message);
    } catch (_) {
      if (draft != null) await _removeUnattachedCampaignCover(draft);
      if (mounted)
        toast(
          context,
          'Foto gagal disimpan. Periksa koneksi dan mode akun, lalu coba lagi.',
        );
    } finally {
      if (mounted) setState(() => uploadingCover = false);
    }
  }

  Future<void> donate(String campaignTitle) async {
    if (donating) return;
    setState(() => donating = true);
    final pendingKey = pendingDonationKey;
    bool attempted = false;
    bool recorded = false;
    try {
      final pending = await donationPrefs.getStringList(pendingKey);
      if (!mounted) return;
      String requestId;
      int amt;
      if (pending != null) {
        requestId = pending[0];
        amt = int.parse(pending[1]);
      } else {
        int? draftAmount;
        while (true) {
          final selected = await showModalBottomSheet<int>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (_) => DonationAmountSheet(
              campaignTitle: campaignTitle,
              initialAmount: draftAmount,
            ),
          );
          if (!mounted || selected == null) return;
          final balance = await sb.rpc<num>('mobile_balance');
          if (!mounted) return;
          if (balance >= selected) {
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (dialog) => AlertDialog(
                title: const Text('Ringkasan donasi'),
                scrollable: true,
                content: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(campaignTitle,
                          style: Theme.of(dialog).textTheme.titleMedium),
                      const Divider(height: 24),
                      Text('Donasi dari dompet: ${rp(selected)}'),
                      const SizedBox(height: 8),
                      Text('Perkiraan sisa saldo: ${rp(balance - selected)}'),
                    ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('Ubah nominal')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text('Konfirmasi donasi ${rp(selected)}')),
                ],
              ),
            );
            if (!mounted || confirmed == null) return;
            if (!confirmed) {
              draftAmount = selected;
              continue;
            }
            amt = selected;
            break;
          }
          final topup = await showDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: const Text('Saldo belum cukup'),
              content: Text(
                  'Tambahkan minimal ${rp(selected - balance)} untuk donasi ${rp(selected)}.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('Ubah nominal')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('Top up')),
              ],
            ),
          );
          if (!mounted || topup == null) return;
          draftAmount = selected;
          if (topup) {
            await Navigator.of(context).push<void>(MaterialPageRoute<void>(
              builder: (walletContext) => Scaffold(
                appBar: AppBar(title: const Text('Top up untuk donasi')),
                body: WalletPage(
                    onTopup: () => Navigator.of(walletContext).pop()),
              ),
            ));
            if (!mounted) return;
          }
        }
        requestId = const Uuid().v4();
        await donationPrefs.setStringList(pendingKey, [requestId, '$amt']);
      }
      if (!mounted) return;
      attempted = true;
      final receipt = await sb.rpc<Map<String, dynamic>>(
        'mobile_donate_once',
        params: {
          'p_request': requestId,
          'p_campaign': widget.id,
          'p_amount': amt
        },
      );
      recorded = true;
      await clearPendingDonation(pendingKey);
      widget.onDonation?.call();
      if (!mounted) return;
      reload();
      final history = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Bukti donasi'),
          scrollable: true,
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: .8, end: 1),
              duration: MediaQuery.disableAnimationsOf(dialog)
                  ? Duration.zero
                  : const Duration(milliseconds: 420),
              curve: Curves.easeOutBack,
              builder: (_, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: Image.asset('assets/brand/mascot.png', height: 72),
            ),
            const SizedBox(height: 12),
            Text(rp(receipt['amount'] as num),
                style: Theme.of(dialog).textTheme.headlineMedium),
            Text(campaignTitle, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            const Text('Donasi berhasil tercatat.'),
            const SizedBox(height: 8),
            const Text('Nomor referensi'),
            SelectableText(receipt['id'] as String,
                textAlign: TextAlign.center),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Kembali ke kampanye')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Lihat riwayat')),
          ],
        ),
      );
      if (mounted && history == true) {
        await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('Riwayat donasi')),
              body: const WalletPage()),
        ));
      }
    } on PostgrestException catch (error) {
      final message = switch (error.message) {
        'Saldo tidak cukup' => 'Saldo tidak cukup. Tambah saldo di Dompet.',
        'Campaign tidak dapat menerima donasi' =>
          'Kampanye ini tidak dapat menerima donasi.',
        'Donasi minimum Rp5.000' => 'Donasi minimum Rp5.000.',
        _ => null,
      };
      if (attempted && message != null && error.code == 'P0001') {
        await clearPendingDonation(pendingKey);
      }
      if (mounted) {
        toast(
            context,
            message ??
                (attempted
                    ? 'Hasil belum diterima. Ketuk Pulihkan bukti untuk memeriksa permintaan yang sama.'
                    : 'Saldo belum bisa diperiksa. Coba lagi.'));
      }
    } catch (_) {
      if (mounted) {
        toast(
            context,
            recorded
                ? 'Donasi tercatat. Bukti tersedia di Dompet.'
                : attempted
                    ? 'Hasil belum diterima. Ketuk Pulihkan bukti untuk memeriksa permintaan yang sama.'
                    : 'Donasi belum dikirim. Coba lagi.');
      }
    } finally {
      if (mounted)
        setState(() {
          donating = false;
          pendingDonation = donationPrefs.getStringList(pendingKey);
        });
    }
  }

  Future<void> endCampaign({required bool hasDonations}) async {
    if (endingCampaign) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _EndCampaignDialog(hasDonations: hasDonations),
    );
    if (!mounted || reason == null) return;
    setState(() => endingCampaign = true);
    try {
      await sb.rpc<Map<String, dynamic>>(
        'mobile_close_campaign',
        params: {'p_campaign': widget.id, 'p_reason': reason},
      );
      if (!mounted) return;
      reload();
      toast(context, 'Kampanye berhasil diakhiri.');
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Kampanye berhasil diakhiri'),
          content: const Text(
            'Alasan penutupan sudah tercatat. Bukti foto tidak diperlukan karena belum ada donasi.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Selesai'),
            ),
          ],
        ),
      );
    } on PostgrestException catch (error) {
      if (!mounted) return;
      if (error.code == 'P0001') {
        await showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('Kampanye tidak bisa diakhiri'),
            content: Text(error.message),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('Tutup'))
            ],
          ),
        );
        reload();
      } else {
        reload();
        toast(context,
            'Status penutupan belum terkonfirmasi. Periksa detail kampanye.');
      }
    } catch (_) {
      if (mounted) {
        reload();
        toast(context,
            'Status penutupan belum terkonfirmasi. Periksa detail kampanye.');
      }
    } finally {
      if (mounted) setState(() => endingCampaign = false);
    }
  }

  Future<void> uploadProof() async {
    var note = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Bukti Penyaluran'),
        content: TextField(
          onChanged: (value) => note = value,
          decoration: const InputDecoration(labelText: 'Keterangan'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Ambil Foto + GPS'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied)
        perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever)
        throw 'Izin lokasi wajib untuk bukti';
      // Wajib kamera (bukan galeri) agar foto diambil di lokasi saat itu
      final img = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 70,
      );
      if (img == null) return;
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      if (pos.isMocked) throw 'Lokasi palsu (mock GPS) terdeteksi';
      final path = '${widget.id}/${DateTime.now().millisecondsSinceEpoch}.jpg';
      try {
        await sb.storage
            .from('mobile-proofs')
            .uploadBinary(path, await img.readAsBytes());
        await sb
            .from('mobile_proofs')
            .insert({
              'campaign_id': widget.id,
              'user_id': sb.auth.currentUser!.id,
              'note': note.trim(),
              'image_url': path,
              'lat': pos.latitude,
              'lng': pos.longitude,
            })
            .select('id')
            .single();
      } catch (_) {
        try {
          await sb.storage.from('mobile-proofs').remove([path]);
        } catch (_) {
          // Orphaned uploads can be removed after Storage becomes available.
        }
        rethrow;
      }
      reload();
      if (mounted) toast(context, 'Bukti penyaluran berhasil disimpan.');
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Detail Campaign')),
        bottomNavigationBar: FutureBuilder<List<dynamic>>(
          future: f,
          builder: (context, snapshot) {
            if (!snapshot.hasData || snapshot.hasError)
              return const SizedBox.shrink();
            final campaign = snapshot.requireData.first as Map;
            final canDonate = campaign['status'] == 'active' &&
                !_targetReached(campaign) &&
                campaign['owner_id'] != sb.auth.currentUser?.id;
            return FutureBuilder<List<String>?>(
              future: pendingDonation,
              builder: (context, pending) {
                final recovering = pending.data != null;
                if (!canDonate && !recovering) return const SizedBox.shrink();
                return Material(
                  elevation: 8,
                  color: Theme.of(context).colorScheme.surface,
                  child: SafeArea(
                    minimum: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xffad3a36)),
                      onPressed: donating
                          ? null
                          : () => donate(campaign['title'] as String),
                      icon: const Icon(Icons.favorite),
                      label: Text(donating
                          ? 'Memproses…'
                          : recovering
                              ? 'Pulihkan bukti'
                              : 'Donasi'),
                    ),
                  ),
                );
              },
            );
          },
        ),
        body: FutureBuilder<List<dynamic>>(
          future: f,
          builder: (_, s) {
            if (s.hasError)
              return LoadError(onRetry: () => setState(() => f = _load()));
            if (!s.hasData) return const Center(child: BrandLoading());
            final c = s.data![0] as Map,
                allocs = s.data![1] as List,
                proofs = s.data![2] as List,
                dons = s.data![3] as List;
            final mine = c['owner_id'] == sb.auth.currentUser!.id,
                ended = c['status'] == 'ended';
            final hasDonations = dons.isNotEmpty;
            final closureReason = c['closure_reason'] as String?;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: _CampaignCover(
                    assetId: c['cover_photo'] as int?,
                    url: c['cover_url'] as String?,
                    height: 240,
                  ),
                ),
                const SizedBox(height: 16),
                if (_targetReached(c))
                  const Text('Target berhasil tercapai')
                else if (ended)
                  const Text('Kampanye selesai'),
                if (ended && closureReason != null)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Alasan kampanye diakhiri'),
                    subtitle: Text(closureReason),
                  ),
                if (mine)
                  OutlinedButton.icon(
                    onPressed: uploadingCover ? null : changeCover,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(
                      uploadingCover
                          ? 'Mengunggah foto…'
                          : c['cover_object_path'] == null
                              ? 'Unggah foto campaign'
                              : 'Ganti foto campaign',
                    ),
                  ),
                Text(c['title'], style: Theme.of(context).textTheme.titleLarge),
                if (c['goal'] case final String goal)
                  Text(goal, style: Theme.of(context).textTheme.titleMedium),
                Text(c['description'] ?? ''),
                const SizedBox(height: 8),
                ImpactPanel(
                  color: ImpactTheme.mint,
                  children: [
                    const Text('Dana terkumpul'),
                    Text(
                      rp(c['collected']),
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text('Target ${rp(c['target'])}'),
                    const SizedBox(height: 12),
                    ImpactProgress(
                      collected: c['collected'] as num,
                      target: c['target'] as num,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (!ended && mine)
                  OutlinedButton(
                    onPressed: endingCampaign
                        ? null
                        : () => endCampaign(hasDonations: hasDonations),
                    child:
                        Text(endingCampaign ? 'Menutup…' : 'Akhiri kampanye'),
                  ),
                if (ended && mine && hasDonations)
                  FilledButton.icon(
                    icon: const Icon(Icons.location_on),
                    label: const Text('Unggah Bukti (wajib)'),
                    onPressed: uploadProof,
                  ),
                const Divider(height: 32),
                ImpactPanel(
                  children: [
                    const Text(
                      'Rencana alokasi dana',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (allocs.isEmpty)
                      const Text('Belum ada rencana alokasi.'),
                    for (final a in allocs)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(a['label']),
                        trailing: Text(rp(a['amount'])),
                      ),
                  ],
                ),
                const Divider(height: 32),
                const Text(
                  'Bukti Penyaluran',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                if (!ended && proofs.isEmpty)
                  const Text(
                      'Bukti foto dan lokasi tersedia setelah diunggah penggalang.'),
                if (ended && !hasDonations && proofs.isEmpty)
                  const Text(
                      'Bukti foto tidak diperlukan karena belum ada donasi.'),
                if (ended && hasDonations && proofs.isEmpty)
                  const Card(
                    color: Color(0xFFFFE0B2),
                    child: ListTile(
                      leading: Icon(Icons.warning),
                      title: Text('Penggalang belum mengunggah bukti'),
                    ),
                  ),
                for (final p in proofs)
                  Card(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Image.network(
                          p['signed_url'],
                          errorBuilder: (context, error, stackTrace) =>
                              const Text('Foto bukti gagal dimuat'),
                          height: 200,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                        ListTile(
                          leading: const Icon(Icons.location_on_outlined),
                          title: Text(p['note'] ?? ''),
                          subtitle: Text(
                            'GPS: ${p['lat'].toStringAsFixed(5)}, ${p['lng'].toStringAsFixed(5)}\n${'${p['created_at']}'.substring(0, 16)}',
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 32),
                const Text(
                  'Daftar Donatur',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                for (final d in dons)
                  ListTile(
                    dense: true,
                    title: Text(d['profiles']?['name'] ?? 'Anonim'),
                    trailing: Text(rp(d['amount'])),
                  ),
              ],
            );
          },
        ),
      );
}

class _EndCampaignDialog extends StatefulWidget {
  const _EndCampaignDialog({required this.hasDonations});

  final bool hasDonations;

  @override
  State<_EndCampaignDialog> createState() => _EndCampaignDialogState();
}

class _EndCampaignDialogState extends State<_EndCampaignDialog> {
  String reason = '';

  @override
  Widget build(BuildContext context) {
    if (widget.hasDonations) {
      return AlertDialog(
        title: const Text('Kampanye tidak bisa diakhiri'),
        content: const Text('Kampanye ini sudah menerima minimal satu donasi.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Tutup')),
        ],
      );
    }
    return AlertDialog(
      title: const Text('Akhiri kampanye?'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
              'Kampanye akan berhenti menerima donasi. Alasan penutupan tampil di detail kampanye.'),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(labelText: 'Alasan penutupan'),
            minLines: 2,
            maxLines: 4,
            maxLength: 500,
            onChanged: (value) => setState(() => reason = value.trim()),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Batal')),
        FilledButton(
          onPressed:
              reason.isEmpty ? null : () => Navigator.pop(context, reason),
          child: const Text('Konfirmasi penutupan'),
        ),
      ],
    );
  }
}
