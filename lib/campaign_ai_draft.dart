import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'impact_theme.dart';
import 'main.dart';

/// A single fund allocation line generated or reconciled for a campaign draft.
class CampaignAllocationDraft {
  const CampaignAllocationDraft({required this.label, required this.amount});

  final String label;
  final int amount;

  factory CampaignAllocationDraft.fromJson(Map<String, dynamic> json) {
    final label = (json['label'] as String? ?? '').trim();
    final rawAmount = json['amount'];
    final amount = rawAmount is num ? rawAmount.round() : 0;
    return CampaignAllocationDraft(label: label, amount: amount);
  }

  Map<String, dynamic> toJson() => {'label': label, 'amount': amount};
}

/// Structured campaign draft returned by the Gemini Edge Function.
class CampaignDraft {
  const CampaignDraft({
    required this.title,
    required this.description,
    required this.target,
    required this.allocations,
  });

  final String title;
  final String description;
  final int target;
  final List<CampaignAllocationDraft> allocations;

  factory CampaignDraft.fromJson(
    Map<String, dynamic> json, {
    int? requestedTarget,
  }) {
    final title = (json['title'] as String? ?? '').trim();
    final description = (json['description'] as String? ?? '').trim();
    if (title.isEmpty || description.isEmpty) {
      throw const CampaignDraftException(
        'Respons AI tidak menyertakan judul atau deskripsi kampanye.',
      );
    }

    final rawTarget = json['target'];
    final parsedTarget = rawTarget is num ? rawTarget.round() : 0;
    final target = (requestedTarget != null && requestedTarget >= 5000)
        ? requestedTarget
        : (parsedTarget >= 5000 ? parsedTarget : 500000);

    final rawList = json['allocations'];
    final validItems = <CampaignAllocationDraft>[];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is Map) {
          final parsed = CampaignAllocationDraft.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (parsed.label.isNotEmpty && parsed.amount > 0) {
            validItems.add(parsed);
          }
        }
      }
    }

    return CampaignDraft(
      title: title,
      description: description,
      target: target,
      allocations: reconcileAllocationsToTarget(validItems, target),
    );
  }
}

/// Ensures allocation line items are non-empty and sum strictly to [target].
List<CampaignAllocationDraft> reconcileAllocationsToTarget(
  List<CampaignAllocationDraft> items,
  int target,
) {
  if (target <= 0) {
    throw ArgumentError.value(target, 'target', 'Must be positive');
  }

  final valid = items
      .where((item) => item.label.trim().isNotEmpty && item.amount > 0)
      .map(
        (item) => CampaignAllocationDraft(
          label: item.label.trim(),
          amount: item.amount,
        ),
      )
      .toList();

  if (valid.isEmpty) {
    return [
      CampaignAllocationDraft(
        label: 'Penyaluran bantuan utama',
        amount: target,
      ),
    ];
  }

  final currentSum = valid.fold<int>(0, (sum, item) => sum + item.amount);
  if (currentSum == target) {
    return List.unmodifiable(valid);
  }

  final scaled = <CampaignAllocationDraft>[
    for (final item in valid)
      CampaignAllocationDraft(
        label: item.label,
        amount: ((item.amount / currentSum) * target)
            .round()
            .clamp(1, target),
      ),
  ];

  final scaledSum = scaled.fold<int>(0, (sum, item) => sum + item.amount);
  final diff = target - scaledSum;
  final last = scaled.last;
  if (last.amount + diff > 0) {
    scaled[scaled.length - 1] = CampaignAllocationDraft(
      label: last.label,
      amount: last.amount + diff,
    );
    return List.unmodifiable(scaled);
  }

  return [
    CampaignAllocationDraft(label: valid.first.label, amount: target),
  ];
}

/// Domain exception surfaced when Gemini draft generation fails.
class CampaignDraftException implements Exception {
  const CampaignDraftException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Function signature for generating a structured campaign draft from an idea.
typedef CampaignDraftGenerator = Future<CampaignDraft> Function({
  required String idea,
  int? targetRp,
});

String _extractFunctionErrorMessage(FunctionException error) {
  final details = error.details;
  if (details is Map && details['error'] is String) {
    final message = (details['error'] as String).trim();
    if (message.isNotEmpty) return message;
  }
  if (details is String && details.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(details);
      if (decoded is Map && decoded['error'] is String) {
        final message = (decoded['error'] as String).trim();
        if (message.isNotEmpty) return message;
      }
    } catch (_) {
      // Non-JSON details fall through to status-based messaging.
    }
  }
  return switch (error.status) {
    401 => 'Sesi login tidak valid. Silakan masuk ulang.',
    404 =>
      'Layanan AI belum aktif di Supabase. Deploy fungsi gemini-campaign-draft.',
    503 => 'GEMINI_API_KEY belum diatur pada server Supabase.',
    _ => 'Gagal membuat draf AI. Periksa koneksi lalu coba lagi.',
  };
}

/// Calls the `gemini-campaign-draft` Supabase Edge Function to generate a draft.
Future<CampaignDraft> generateCampaignDraftWithGemini({
  required String idea,
  int? targetRp,
}) async {
  final trimmedIdea = idea.trim();
  if (trimmedIdea.isEmpty) {
    throw const CampaignDraftException(
      'Tuliskan ide kampanye terlebih dahulu.',
    );
  }

  try {
    final response = await sb.functions.invoke(
      'gemini-campaign-draft',
      body: {
        'idea': trimmedIdea,
        if (targetRp != null && targetRp > 0) 'target_rp': targetRp,
      },
    );

    final rawData = response.data;
    final Map<String, dynamic> json;
    if (rawData is Map<String, dynamic>) {
      json = rawData;
    } else if (rawData is Map) {
      json = Map<String, dynamic>.from(rawData);
    } else if (rawData is String && rawData.trim().isNotEmpty) {
      final decoded = jsonDecode(rawData);
      if (decoded is! Map) {
        throw const CampaignDraftException('Format respons AI tidak valid.');
      }
      json = Map<String, dynamic>.from(decoded);
    } else {
      throw const CampaignDraftException('Layanan AI tidak mengembalikan data.');
    }

    return CampaignDraft.fromJson(json, requestedTarget: targetRp);
  } on CampaignDraftException {
    rethrow;
  } on FunctionException catch (error) {
    throw CampaignDraftException(_extractFunctionErrorMessage(error));
  } catch (_) {
    throw const CampaignDraftException(
      'Gagal terhubung ke layanan AI. Periksa koneksi lalu coba lagi.',
    );
  }
}

/// Card widget allowing fundraisers to generate a structured campaign draft via Gemini.
class CampaignAiDraftCard extends StatefulWidget {
  const CampaignAiDraftCard({
    super.key,
    required this.readTargetRp,
    required this.onApplyDraft,
    this.generateDraft,
    this.disabled = false,
  });

  final int? Function() readTargetRp;
  final ValueChanged<CampaignDraft> onApplyDraft;
  final CampaignDraftGenerator? generateDraft;
  final bool disabled;

  @override
  State<CampaignAiDraftCard> createState() => _CampaignAiDraftCardState();
}

class _CampaignAiDraftCardState extends State<CampaignAiDraftCard>
    with AutomaticKeepAliveClientMixin {
  final ideaController = TextEditingController();
  bool generating = false;
  String? errorMessage;
  bool applied = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    ideaController.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    if (generating || widget.disabled) return;
    final idea = ideaController.text.trim();
    if (idea.isEmpty) {
      setState(() {
        errorMessage = 'Tuliskan ide singkat kampanye terlebih dahulu.';
        applied = false;
      });
      return;
    }

    setState(() {
      generating = true;
      errorMessage = null;
      applied = false;
    });

    try {
      final generator = widget.generateDraft ?? generateCampaignDraftWithGemini;
      final draft = await generator(
        idea: idea,
        targetRp: widget.readTargetRp(),
      );
      if (!mounted) return;
      widget.onApplyDraft(draft);
      setState(() => applied = true);
    } on CampaignDraftException catch (error) {
      if (mounted) setState(() => errorMessage = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => errorMessage =
              'Draf AI gagal dibuat. Periksa koneksi lalu coba lagi.',
        );
      }
    } finally {
      if (mounted) setState(() => generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return ImpactPanel(
      color: ImpactTheme.mint,
      children: [
        Row(
          children: [
            const Icon(Icons.auto_awesome, color: ImpactTheme.emerald),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Asisten Draf AI (Gemini)',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: ImpactTheme.ink,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Tulis ide singkat kampanye. AI akan menyusun judul, deskripsi, target, dan rincian alokasi yang tepat sama dengan target.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: ideaController,
          enabled: !generating && !widget.disabled,
          maxLines: 2,
          maxLength: 600,
          decoration: const InputDecoration(
            labelText: 'Ide kampanye',
            hintText:
                'Contoh: 80 paket sembako untuk warga terdampak banjir di Demak',
          ),
        ),
        if (errorMessage != null) ...[
          const SizedBox(height: 6),
          Text(
            errorMessage!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (applied) ...[
          const SizedBox(height: 6),
          Text(
            'Draf AI diterapkan ke formulir. Tinjau kembali sebelum menerbitkan.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: ImpactTheme.emerald,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: generating || widget.disabled ? null : _generate,
          icon: generating
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.auto_awesome),
          label: Text(generating ? 'Menyusun draf…' : 'Buat Draf AI'),
        ),
      ],
    );
  }
}
