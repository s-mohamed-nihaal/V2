import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:unani_academy/core/theme/app_theme.dart';
import 'package:unani_academy/features/admin/admin_panel.dart';
import 'package:unani_academy/features/courses/courses_screen.dart';
import 'package:unani_academy/features/courses/data/course_model.dart';
import 'package:unani_academy/features/courses/data/course_repository.dart';
import 'package:unani_academy/features/courses/data/material_model.dart';
import 'package:unani_academy/features/courses/presentation/subject_notes_screen.dart';
import 'package:unani_academy/features/courses/presentation/subject_pdf_screens.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      anonKey: 'test-anon-key',
    );
  });

  group('MaterialModel free/premium & attachments', () {
    test('parses free access_type and attachments', () {
      final model = MaterialModel.fromJson({
        'id': 'mat-1',
        'year': 'First Year',
        'subject': 'Anatomy',
        'subject_id': 'anatomy',
        'file_name': 'bones.pdf',
        'file_url': 'https://cdn.example.com/bones.pdf',
        'storage_path': 'uploads/free/pdfs/bones.pdf',
        'media_type': 'pdf',
        'title': 'Bones Overview',
        'access_type': 'free',
        'attachments': [
          {
            'name': 'diagram.png',
            'url': 'https://cdn.example.com/diagram.png',
            'storage_path': 'uploads/free/attachments/diagram.png',
            'file_type': 'image',
          },
        ],
        'created_at': '2026-01-01T00:00:00.000Z',
      });

      expect(model.isFree, isTrue);
      expect(model.isPremium, isFalse);
      expect(model.attachments.length, 1);
      expect(model.attachments.first.isImage, isTrue);
    });

    test('defaults missing access_type to premium (fail-closed)', () {
      final model = MaterialModel.fromJson({
        'id': 'mat-2',
        'year': 'First Year',
        'subject': 'Anatomy',
        'file_name': 'premium.pdf',
        'file_url': 'https://cdn.example.com/premium.pdf',
        'storage_path': 'uploads/premium/pdfs/premium.pdf',
        'created_at': '2026-01-01T00:00:00.000Z',
      });

      expect(model.isFree, isFalse);
      expect(model.isPremium, isTrue);
    });
  });

  group('CourseRepository code-level access gating', () {
    test('fetchPremiumMaterialsBySubject throws PremiumAccessDeniedException when unauthenticated', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final repo = container.read(courseRepositoryProvider);

      expect(
        () => repo.fetchPremiumMaterialsBySubject(
          year: 'First Year',
          subject: 'Anatomy',
          subjectId: 'anatomy',
        ),
        throwsA(isA<PremiumAccessDeniedException>()),
      );
    });
  });

  group('UI flows: Notes listing, Subject page, PDF screens, Admin Panel', () {
    final sampleCourse = Course(
      id: 'course-anatomy-1',
      title: 'Anatomy Notes',
      subject: 'Anatomy',
      subjectId: 'anatomy',
      price: 299,
      year: 'First Year',
      fileUrl: '',
      createdAt: DateTime(2026, 1, 1),
    );

    final freeMaterial = MaterialModel(
      id: 'free-1',
      year: 'First Year',
      subject: 'Anatomy',
      subjectId: 'anatomy',
      fileName: 'intro_anatomy.pdf',
      fileUrl: 'https://example.com/intro_anatomy.pdf',
      storagePath: 'uploads/free/pdfs/intro_anatomy.pdf',
      mediaType: 'pdf',
      title: 'Intro to Anatomy',
      accessType: MaterialModel.accessFree,
      attachments: const [
        MaterialAttachment(
          name: 'summary_sheet.pdf',
          url: 'https://example.com/summary_sheet.pdf',
          fileType: 'pdf',
        ),
      ],
      createdAt: DateTime(2026, 1, 1),
    );

    final premiumMaterial = MaterialModel(
      id: 'prem-1',
      year: 'First Year',
      subject: 'Anatomy',
      subjectId: 'anatomy',
      fileName: 'full_anatomy.pdf',
      fileUrl: 'https://example.com/full_anatomy.pdf',
      storagePath: 'uploads/premium/pdfs/full_anatomy.pdf',
      mediaType: 'pdf',
      title: 'Complete Anatomy Notes',
      accessType: MaterialModel.accessPremium,
      attachments: const [
        MaterialAttachment(
          name: 'exam_diagrams.pdf',
          url: 'https://example.com/exam_diagrams.pdf',
          fileType: 'pdf',
        ),
      ],
      createdAt: DateTime(2026, 1, 1),
    );

    testWidgets('CoursesScreen hides inline price/unlock text and navigates to SubjectNotesScreen on tap', (tester) async {
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const CoursesScreen(),
          ),
          GoRoute(
            path: '/subject_notes',
            builder: (context, state) {
              final data = state.extra as Map<String, dynamic>;
              return SubjectNotesScreen(
                year: data['year'] as String,
                subject: data['subject'] as String,
                subjectId: data['subject_id'] as String?,
                course: data['course'] as Map<String, dynamic>?,
              );
            },
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coursesByYearProvider('First Year').overrideWith((ref) async => [sampleCourse]),
            coursesByYearProvider('Second Year').overrideWith((ref) async => const []),
            coursesByYearProvider('Final Year').overrideWith((ref) async => const []),
            freeMaterialsBySubjectProvider.overrideWith((ref, key) async => [freeMaterial]),
            verifiedPremiumAccessProvider.overrideWith((ref, key) async => false),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Anatomy'), findsOneWidget);
      expect(find.text('₹299'), findsNothing);
      expect(find.text('Tap to unlock'), findsNothing);
      expect(find.text('Unlocked ✓'), findsNothing);

      await tester.tap(find.text('Anatomy'));
      await tester.pumpAndSettle();

      expect(find.byType(SubjectNotesScreen), findsOneWidget);
      expect(find.text('Free Content'), findsOneWidget);
      expect(find.text('Premium Content'), findsOneWidget);
    });

    testWidgets('SubjectNotesScreen shows Free Content above Premium Content with orange payment button', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coursesByYearProvider('First Year').overrideWith((ref) async => [sampleCourse]),
            freeMaterialsBySubjectProvider.overrideWith((ref, key) async => [freeMaterial]),
            verifiedPremiumAccessProvider.overrideWith((ref, key) async => false),
          ],
          child: MaterialApp(
            home: SubjectNotesScreen(
              year: 'First Year',
              subject: 'Anatomy',
              subjectId: 'anatomy',
              course: sampleCourse.toJson(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final freeTop = tester.getTopLeft(find.text('Free Content')).dy;
      final premTop = tester.getTopLeft(find.text('Premium Content')).dy;
      expect(freeTop, lessThan(premTop));

      expect(find.text('Intro to Anatomy'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
      expect(find.text('Unlock Premium — ₹299'), findsOneWidget);

      final buttonContainer = tester.widget<Container>(
        find.ancestor(
          of: find.text('Unlock Premium — ₹299'),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).gradient == AppTheme.accentGradient,
          ),
        ),
      );
      expect(buttonContainer, isNotNull);
    });

    testWidgets('FreePdfScreen displays free PDFs and attachments without payment', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            freeMaterialsBySubjectProvider.overrideWith((ref, key) async => [freeMaterial]),
          ],
          child: const MaterialApp(
            home: FreePdfScreen(
              year: 'First Year',
              subject: 'Anatomy',
              subjectId: 'anatomy',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Intro to Anatomy'), findsOneWidget);
      expect(find.text('Attachments (1)'), findsOneWidget);
      expect(find.text('summary_sheet.pdf'), findsOneWidget);
    });

    testWidgets('PremiumPdfScreen blocks unpaid users', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            verifiedPremiumAccessProvider.overrideWith((ref, key) async => false),
            premiumMaterialsBySubjectProvider.overrideWith((ref, key) async => [premiumMaterial]),
          ],
          child: MaterialApp(
            home: PremiumPdfScreen(
              year: 'First Year',
              subject: 'Anatomy',
              subjectId: 'anatomy',
              course: sampleCourse.toJson(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Premium Content Locked'), findsOneWidget);
      expect(find.text('Complete Anatomy Notes'), findsNothing);
    });

    testWidgets('PremiumPdfScreen shows premium PDFs and attachments when verified', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            verifiedPremiumAccessProvider.overrideWith((ref, key) async => true),
            premiumMaterialsBySubjectProvider.overrideWith((ref, key) async => [premiumMaterial]),
          ],
          child: MaterialApp(
            home: PremiumPdfScreen(
              year: 'First Year',
              subject: 'Anatomy',
              subjectId: 'anatomy',
              course: sampleCourse.toJson(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Complete Anatomy Notes'), findsOneWidget);
      expect(find.text('exam_diagrams.pdf'), findsOneWidget);
    });

    testWidgets('AdminPanel includes Free and Premium selection step', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            allMaterialsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            home: AdminPanel(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('2. Choose Free or Premium'), findsOneWidget);
      expect(find.text('Free'), findsOneWidget);
      expect(find.text('Premium'), findsOneWidget);
      expect(find.text('Select Free or Premium to Publish'), findsOneWidget);

      await tester.tap(find.text('Free'));
      await tester.pumpAndSettle();
      expect(find.text('Publish to Free Content'), findsOneWidget);

      await tester.tap(find.text('Premium'));
      await tester.pumpAndSettle();
      expect(find.text('Publish to Premium Content'), findsOneWidget);
      expect(find.text('Video Lecture'), findsOneWidget);
    });
  });
}
