import 'dart:async';

import 'package:donasi_transparan/campaign.dart';
import 'package:donasi_transparan/campaign_ai_draft.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reconcileAllocationsToTarget preserves exact sum and positive amounts', () {
    final reconciled = reconcileAllocationsToTarget(
      const [
        CampaignAllocationDraft(label: 'Sembako', amount: 600000),
        CampaignAllocationDraft(label: 'Distribusi', amount: 300000),
      ],
      1200000,
    );

    expect(reconciled, hasLength(2));
    expect(reconciled.fold<int>(0, (sum, item) => sum + item.amount), 1200000);
    expect(reconciled.every((item) => item.amount > 0), isTrue);
  });

  test('reconcileAllocationsToTarget creates fallback allocation when empty', () {
    final reconciled = reconcileAllocationsToTarget(const [], 500000);
    expect(reconciled.single.amount, 500000);
    expect(reconciled.single.label, isNotEmpty);
  });

  test('CampaignDraft.fromJson respects requestedTarget and rejects blank title', () {
    final draft = CampaignDraft.fromJson({
      'title': 'Bantuan Sembako Demak',
      'description': 'Paket bahan pokok untuk keluarga terdampak banjir.',
      'target': 10000000,
      'allocations': [
        {'label': 'Beras & minyak', 'amount': 7000000},
        {'label': 'Logistik posko', 'amount': 2000000},
      ],
    }, requestedTarget: 12000000);

    expect(draft.title, 'Bantuan Sembako Demak');
    expect(draft.target, 12000000);
    expect(
      draft.allocations.fold<int>(0, (sum, item) => sum + item.amount),
      12000000,
    );

    expect(
      () => CampaignDraft.fromJson({
        'title': ' ',
        'description': 'Deskripsi valid',
        'target': 100000,
        'allocations': [],
      }),
      throwsA(isA<CampaignDraftException>()),
    );
  });

  testWidgets(
    'CreateCampaign AI draft validates empty idea, shows errors, and populates fields',
    (tester) async {
      final completer = Completer<CampaignDraft>();
      int? receivedTarget;
      String? receivedIdea;

      await tester.pumpWidget(
        MaterialApp(
          home: CreateCampaign(
            generateDraft: ({required String idea, int? targetRp}) {
              receivedIdea = idea;
              receivedTarget = targetRp;
              return completer.future;
            },
          ),
        ),
      );

      // Empty idea shows validation message without invoking generator.
      await tester.ensureVisible(find.text('Buat Draf AI'));
      await tester.tap(find.text('Buat Draf AI'));
      await tester.pump();
      expect(
        find.text('Tuliskan ide singkat kampanye terlebih dahulu.'),
        findsOneWidget,
      );
      expect(receivedIdea, isNull);

      // Enter an optional target and campaign idea.
      final scrollable = find.byType(Scrollable).first;
      final targetField = find.widgetWithText(TextField, 'Target dana (Rp)');
      await tester.scrollUntilVisible(targetField, 200, scrollable: scrollable);
      await tester.enterText(targetField, '15000000');

      final ideaField = find.widgetWithText(TextField, 'Ide kampanye');
      await tester.scrollUntilVisible(ideaField, -200, scrollable: scrollable);
      await tester.enterText(ideaField, '80 paket sembako banjir Demak');

      final generateButton = find.widgetWithText(FilledButton, 'Buat Draf AI');
      await tester.scrollUntilVisible(
        generateButton,
        200,
        scrollable: scrollable,
      );
      await tester.ensureVisible(generateButton);
      await tester.tap(generateButton);
      await tester.pump();

      expect(find.text('Menyusun draf…'), findsOneWidget);
      expect(receivedIdea, '80 paket sembako banjir Demak');
      expect(receivedTarget, 15000000);

      completer.complete(
        const CampaignDraft(
          title: 'Sembako Warga Terdampak Banjir Demak',
          description:
              'Pengadaan 80 paket bahan pokok dan distribusi ke posko warga.',
          target: 15000000,
          allocations: [
            CampaignAllocationDraft(label: 'Paket beras & lauk', amount: 12000000),
            CampaignAllocationDraft(label: 'Transportasi posko', amount: 3000000),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Sembako Warga Terdampak Banjir Demak'),
        200,
        scrollable: scrollable,
      );
      expect(find.text('Sembako Warga Terdampak Banjir Demak'), findsOneWidget);
      expect(
        find.text('Pengadaan 80 paket bahan pokok dan distribusi ke posko warga.'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('Paket beras & lauk'),
        200,
        scrollable: scrollable,
      );
      expect(find.text('Paket beras & lauk'), findsOneWidget);
      expect(find.text('12000000'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Transportasi posko'),
        200,
        scrollable: scrollable,
      );
      expect(find.text('Transportasi posko'), findsOneWidget);
      expect(find.text('3000000'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(
          'Draf AI diterapkan ke formulir. Tinjau kembali sebelum menerbitkan.',
        ),
        -200,
        scrollable: scrollable,
      );
      expect(
        find.text(
          'Draf AI diterapkan ke formulir. Tinjau kembali sebelum menerbitkan.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('CampaignAiDraftCard surfaces generator errors', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CampaignAiDraftCard(
            readTargetRp: () => null,
            onApplyDraft: (_) {},
            generateDraft: ({required String idea, int? targetRp}) async {
              throw const CampaignDraftException(
                'GEMINI_API_KEY belum diatur pada server Supabase.',
              );
            },
          ),
        ),
      ),
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Ide kampanye'),
      'Renovasi perpustakaan desa',
    );
    await tester.tap(find.text('Buat Draf AI'));
    await tester.pumpAndSettle();

    expect(
      find.text('GEMINI_API_KEY belum diatur pada server Supabase.'),
      findsOneWidget,
    );
  });
}
