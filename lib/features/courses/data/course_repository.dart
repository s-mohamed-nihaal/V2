import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/providers/supabase_provider.dart';
import 'course_model.dart';
import 'material_model.dart';

import '../../../core/services/persistence_service.dart';

class PremiumAccessDeniedException implements Exception {
  final String message;
  const PremiumAccessDeniedException([
    this.message = 'Verified payment is required to access premium content.',
  ]);

  @override
  String toString() => message;
}

typedef SubjectQueryKey = ({
  String year,
  String subject,
  String? subjectId,
  String? courseId,
});

final courseRepositoryProvider = Provider<CourseRepository>((ref) {
  return CourseRepository(ref.watch(supabaseProvider), ref.watch(persistenceServiceProvider));
});

final materialsBySubjectProvider = FutureProvider.family<List<MaterialModel>, Map<String, String>>((ref, params) async {
  final year = params['year']!;
  final subjectId = params['subject_id']!; // Use subject_id
  return ref.watch(courseRepositoryProvider).fetchMaterialsBySubject(year, subjectId);
});

final freeMaterialsBySubjectProvider =
    FutureProvider.family<List<MaterialModel>, SubjectQueryKey>((ref, key) async {
  return ref.watch(courseRepositoryProvider).fetchFreeMaterialsBySubject(
        year: key.year,
        subject: key.subject,
        subjectId: key.subjectId,
      );
});

final verifiedPremiumAccessProvider =
    FutureProvider.family<bool, SubjectQueryKey>((ref, key) async {
  ref.watch(purchaseStatusNotifierProvider);
  return ref.watch(courseRepositoryProvider).hasVerifiedPremiumAccess(
        year: key.year,
        subject: key.subject,
        subjectId: key.subjectId,
        courseId: key.courseId,
      );
});

final premiumMaterialsBySubjectProvider =
    FutureProvider.family<List<MaterialModel>, SubjectQueryKey>((ref, key) async {
  ref.watch(purchaseStatusNotifierProvider);
  return ref.watch(courseRepositoryProvider).fetchPremiumMaterialsBySubject(
        year: key.year,
        subject: key.subject,
        subjectId: key.subjectId,
        courseId: key.courseId,
      );
});

final allMaterialsProvider = FutureProvider<List<MaterialModel>>((ref) async {
  return ref.watch(courseRepositoryProvider).fetchAllMaterials();
});

final coursesByYearProvider = FutureProvider.family<List<Course>, String>((ref, year) async {
  return ref.watch(courseRepositoryProvider).fetchCoursesByYear(year);
});

final recentCoursesProvider = FutureProvider<List<Course>>((ref) async {
  return ref.watch(courseRepositoryProvider).fetchRecentCourses();
});

final allCoursesProvider = FutureProvider<List<Course>>((ref) async {
  return ref.watch(courseRepositoryProvider).fetchAllCourses();
});

final purchaseHistoryProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  return ref.watch(courseRepositoryProvider).fetchPurchases();
});

final unlockedSubjectsProvider = FutureProvider<Set<String>>((ref) async {
  final repo = ref.watch(courseRepositoryProvider);
  return repo.fetchUnlockedSubjectNames();
});

/// A simpler provider to handle the refresh logic.
final purchaseStatusNotifierProvider = StateProvider<int>((ref) => 0);

class CourseRepository {
  final SupabaseClient _supabase;
  final PersistenceService _persistence;
  static const _bucket = 'study-materials';

  CourseRepository(this._supabase, this._persistence);

  // ─── Helper: Sanitize file name ────────────────────────────────────────────
  /// Aggressively sanitizes a filename for URL safety.
  /// 1. Lowercase everything.
  /// 2. Replace all whitespace (spaces, tabs, newlines) with underscores.
  /// 3. Remove all non-alphanumeric characters except underscores, hyphens, and dots.
  static String sanitizeFileName(String rawName) {
    String name = rawName.toLowerCase();
    
    // Replace all whitespace sequences with a single underscore
    name = name.replaceAll(RegExp(r'\s+'), '_');
    
    // Remove characters that aren't letters, numbers, underscores, hyphens, or dots
    name = name.replaceAll(RegExp(r'[^a-z0-9_\-\.]'), '_');
    
    // Ensure it ends with .pdf if it's supposed to be a PDF
    if (!name.endsWith('.pdf') && !name.contains('.')) {
      name = '$name.pdf';
    }
    
    return name;
  }

  // ─── Courses ────────────────────────────────────────────────────────────────

  Future<List<Course>> fetchCoursesByYear(String year) async {
    final response = await _supabase
        .from('courses')
        .select()
        .eq('year', year)
        .order('created_at', ascending: false);
    
    final allCourses = (response as List).map((json) => Course.fromJson(json)).toList();
    
    // Deduplicate by normalized SUBJECT name (e.g., "Physiology" vs "Physiology Notes")
    final uniqueCoursesMap = <String, Course>{};
    for (final course in allCourses) {
      final rawKey = course.subject ?? course.title;
      final key = rawKey.toLowerCase().replaceAll('notes', '').trim();
      if (!uniqueCoursesMap.containsKey(key)) {
        uniqueCoursesMap[key] = course;
      }
    }
    return uniqueCoursesMap.values.toList();
  }

  Future<List<Course>> fetchRecentCourses({int limit = 6}) async {
    final response = await _supabase
        .from('courses')
        .select()
        .order('created_at', ascending: false);
    
    final allCourses = (response as List).map((json) => Course.fromJson(json)).toList();
    
    // Deduplicate by title/subject
    final uniqueCoursesMap = <String, Course>{};
    for (final course in allCourses) {
      final key = course.subject ?? course.title;
      if (!uniqueCoursesMap.containsKey(key)) {
        uniqueCoursesMap[key] = course;
      }
    }
    
    final list = uniqueCoursesMap.values.toList();
    return list.take(limit).toList();
  }

  Future<List<Course>> fetchAllCourses() async {
    final response = await _supabase
        .from('courses')
        .select()
        .order('created_at', ascending: false);
    
    final allCourses = (response as List).map((json) => Course.fromJson(json)).toList();
    
    // Deduplicate
    final uniqueCoursesMap = <String, Course>{};
    for (final course in allCourses) {
      final key = course.subject ?? course.title;
      if (!uniqueCoursesMap.containsKey(key)) {
        uniqueCoursesMap[key] = course;
      }
    }
    return uniqueCoursesMap.values.toList();
  }

  // ─── Materials ──────────────────────────────────────────────────────────────

  bool _matchesSubject(
    MaterialModel m, {
    required String year,
    required String subject,
    String? subjectId,
  }) {
    final normalizedMaterialYear = _normalizeYear(m.year);
    final normalizedTargetYear = _normalizeYear(year);
    final yearMatch = normalizedMaterialYear == normalizedTargetYear;
    if (!yearMatch) return false;

    if (subjectId != null &&
        subjectId.trim().isNotEmpty &&
        m.subjectId != null &&
        m.subjectId!.trim().isNotEmpty) {
      return m.subjectId!.trim().toLowerCase() == subjectId.trim().toLowerCase();
    }

    final materialSubj = m.subject.toLowerCase().replaceAll('notes', '').trim();
    final targetSubj = subject.toLowerCase().replaceAll('notes', '').trim();
    return materialSubj == targetSubj;
  }

  static String _normalizeYear(String rawYear) {
    final lower = rawYear.toLowerCase().trim();
    if (lower == 'year 1' || lower == 'first year') return 'first year';
    if (lower == 'year 2' || lower == 'second year') return 'second year';
    if (lower == 'year 3' || lower == 'year 4' || lower == 'final year') return 'final year';
    return lower;
  }

  /// Verifies in code against Supabase `purchases` that the current signed-in
  /// user has an active, non-expired purchase covering this subject (or its
  /// year combo package). Fails closed (returns false) when unauthenticated or
  /// on lookup errors.
  Future<bool> hasVerifiedPremiumAccess({
    required String year,
    required String subject,
    String? subjectId,
    String? courseId,
  }) async {
    final user = _supabase.auth.currentUser;
    if (user == null) return false;

    try {
      final response = await _supabase
          .from('purchases')
          .select('*')
          .eq('user_id', user.id)
          .order('purchased_at', ascending: false);

      final purchases = List<Map<String, dynamic>>.from(response);
      final normalizedSubject = subject.toLowerCase().replaceAll('notes', '').trim();
      final normalizedYear = _normalizeYear(year);

      for (final p in purchases) {
        final status = (p['status'] as String? ?? 'active').toLowerCase().trim();
        if (status != 'active') continue;

        final expiryStr = (p['valid_until'] ?? p['expires_at']) as String?;
        if (expiryStr == null) continue;
        final expiry = DateTime.tryParse(expiryStr);
        if (expiry == null || !DateTime.now().isBefore(expiry)) {
          continue;
        }

        final purchasedCourseId = (p['course_id'] as String? ?? '').trim();
        if (courseId != null &&
            courseId.trim().isNotEmpty &&
            purchasedCourseId == courseId.trim()) {
          return true;
        }

        final courseName = (p['course_name'] as String? ?? '').trim();
        final lowerCourse = courseName.toLowerCase();
        final normalizedCourse = lowerCourse.replaceAll('notes', '').trim();

        if (normalizedCourse.isNotEmpty && normalizedCourse == normalizedSubject) {
          return true;
        }

        if (subjectId != null &&
            subjectId.trim().isNotEmpty &&
            lowerCourse == subjectId.trim().toLowerCase()) {
          return true;
        }

        if (lowerCourse.contains('combo') || lowerCourse.contains('package')) {
          if (normalizedYear == 'first year' &&
              (lowerCourse.contains('first') || lowerCourse.contains('year 1'))) {
            return true;
          }
          if (normalizedYear == 'second year' &&
              (lowerCourse.contains('second') || lowerCourse.contains('year 2'))) {
            return true;
          }
          if (normalizedYear == 'final year' &&
              (lowerCourse.contains('final') ||
                  lowerCourse.contains('year 3') ||
                  lowerCourse.contains('year 4'))) {
            return true;
          }
        }
      }
      return false;
    } catch (e) {
      debugPrint('[VERIFY ACCESS ERROR] $e');
      return false;
    }
  }

  Future<List<MaterialModel>> fetchFreeMaterialsBySubject({
    required String year,
    required String subject,
    String? subjectId,
  }) async {
    final all = await fetchAllMaterials();
    return all
        .where((m) =>
            m.isFree &&
            m.mediaType != 'video' &&
            _matchesSubject(m, year: year, subject: subject, subjectId: subjectId))
        .toList();
  }

  Future<List<MaterialModel>> fetchPremiumMaterialsBySubject({
    required String year,
    required String subject,
    String? subjectId,
    String? courseId,
  }) async {
    final hasAccess = await hasVerifiedPremiumAccess(
      year: year,
      subject: subject,
      subjectId: subjectId,
      courseId: courseId,
    );
    if (!hasAccess) {
      throw PremiumAccessDeniedException(
        'Verified payment is required to access premium notes for $subject.',
      );
    }

    final all = await fetchAllMaterials();
    return all
        .where((m) =>
            m.isPremium &&
            _matchesSubject(m, year: year, subject: subject, subjectId: subjectId))
        .toList();
  }

  Future<List<MaterialModel>> fetchMaterialsBySubject(String year, String subjectId) async {
    try {
      debugPrint('[FETCH] Materials for year=$year, subjectId=$subjectId');
      final response = await _supabase
          .from('materials')
          .select()
          .eq('year', year)
          .eq('subject_id', subjectId) // Use subject_id
          .order('created_at', ascending: false);

      if ((response as List).isEmpty) return [];

      return response.map((json) => MaterialModel.fromJson(json)).toList();
    } catch (e) {
      debugPrint('[FETCH ERROR] $e');
      rethrow;
    }
  }

  Future<List<MaterialModel>> fetchAllMaterials() async {
    try {
      final response = await _supabase
          .from('materials')
          .select()
          .order('created_at', ascending: false);

      if ((response as List).isEmpty) return [];

      return response.map((json) => MaterialModel.fromJson(json)).toList();
    } catch (e) {
      debugPrint('[FETCH ALL ERROR] $e');
      rethrow;
    }
  }

  static String _contentTypeForFileName(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.txt')) return 'text/plain';
    return 'application/octet-stream';
  }

  /// Uploads media content (PDF/Video) along with optional attachments and thumbnail.
  /// [accessType] must be either `MaterialModel.accessFree` or `MaterialModel.accessPremium`.
  Future<String> uploadMedia({
    required String year,
    required String subject,
    required String subjectId, // Added subjectId
    required String mediaType, // 'pdf' or 'video'
    required String accessType, // 'free' or 'premium'
    required String mainFileName,
    required Uint8List mainFileBytes,
    String? title,
    List<AttachmentUploadFile> attachments = const [],
    String? thumbFileName,
    Uint8List? thumbBytes,
  }) async {
    if (accessType != MaterialModel.accessFree &&
        accessType != MaterialModel.accessPremium) {
      throw ArgumentError('Invalid accessType: $accessType. Must be free or premium.');
    }

    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch.toString();

      // 1. Upload Main Content (PDF/Video)
      final cleanMainName = sanitizeFileName(mainFileName);
      final subFolder = mediaType == 'video' ? 'videos' : 'pdfs';
      final mainStoragePath = 'uploads/$accessType/$subFolder/${timestamp}_$cleanMainName';

      await _supabase.storage.from(_bucket).uploadBinary(
            mainStoragePath,
            mainFileBytes,
            fileOptions: FileOptions(
              contentType: _contentTypeForFileName(cleanMainName),
              cacheControl: '3600',
              upsert: true,
            ),
          );
      final mainUrl = _supabase.storage.from(_bucket).getPublicUrl(mainStoragePath);

      // 2. Upload Attachments (PDFs / images / docs)
      final uploadedAttachments = <Map<String, dynamic>>[];
      for (var i = 0; i < attachments.length; i++) {
        final att = attachments[i];
        final cleanAttName = sanitizeFileName(att.fileName);
        final attStoragePath =
            'uploads/$accessType/attachments/${timestamp}_${i}_$cleanAttName';

        await _supabase.storage.from(_bucket).uploadBinary(
              attStoragePath,
              att.bytes,
              fileOptions: FileOptions(
                contentType: _contentTypeForFileName(cleanAttName),
                cacheControl: '3600',
                upsert: true,
              ),
            );
        final attUrl = _supabase.storage.from(_bucket).getPublicUrl(attStoragePath);
        uploadedAttachments.add({
          'name': att.fileName,
          'url': attUrl,
          'storage_path': attStoragePath,
          'file_type': MaterialAttachment.inferTypeFromName(cleanAttName),
        });
      }

      // 3. Upload Optional Thumbnail
      String? thumbUrl;
      if (thumbFileName != null && thumbBytes != null) {
        final cleanThumbName = sanitizeFileName(thumbFileName);
        final thumbStoragePath = 'uploads/images/${timestamp}_$cleanThumbName';
        await _supabase.storage.from(_bucket).uploadBinary(
              thumbStoragePath,
              thumbBytes,
              fileOptions: const FileOptions(contentType: 'image/jpeg'),
            );
        thumbUrl = _supabase.storage.from(_bucket).getPublicUrl(thumbStoragePath);
      }

      final resolvedTitle = (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : cleanMainName
              .split('.')
              .first
              .replaceAll('_', ' ')
              .replaceAll(RegExp(r'^\d+_'), '');

      // 4. Save to Database
      await _supabase.from('materials').insert({
        'year': year,
        'subject': subject,
        'subject_id': subjectId, // Include subject_id
        'media_type': mediaType,
        'access_type': accessType,
        'file_name': cleanMainName,
        'file_url': mainUrl, // Always save the main URL here too
        'storage_path': mainStoragePath,
        'image_path': thumbUrl,
        'video_path': mediaType == 'video' ? mainUrl : null, // For videos, also save here
        'attachments': uploadedAttachments,
        'title': resolvedTitle,
      });

      return cleanMainName;
    } catch (e) {
      debugPrint('[MEDIA UPLOAD ERROR] $e');
      rethrow;
    }
  }

  Future<void> deleteMaterial(String id, String fileUrl) async {
    await _supabase.from('materials').delete().eq('id', id);
    try {
      final uri = Uri.parse(fileUrl);
      final pathParts = uri.path.split('/');
      final bucketIndex = pathParts.indexOf(_bucket);
      if (bucketIndex != -1 && bucketIndex + 1 < pathParts.length) {
        final storagePath = pathParts.sublist(bucketIndex + 1).join('/');
        await _supabase.storage.from(_bucket).remove([storagePath]);
      }
    } catch (e) {
      debugPrint('[DELETE STORAGE ERROR] $e');
    }
  }

  // ─── Courses (file upload) ──────────────────────────────────────────────────

  Future<void> uploadCourse({
    required String title,
    required String subject,
    required String subjectId, // Added subjectId
    required int price,
    required String year,
    required String fileName,
    required Uint8List fileBytes,
  }) async {
    final cleanFileName = sanitizeFileName(fileName);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    
    // Use consistent 'uploads/' prefix with timestamp and clean name
    final storagePath = 'uploads/${timestamp}_$cleanFileName';

    await _supabase.storage.from(_bucket).uploadBinary(storagePath, fileBytes);

    final fileUrl = _supabase.storage.from(_bucket).getPublicUrl(storagePath);

    await _supabase.from('courses').insert({
      'title': title,
      'subject': subject,
      'subject_id': subjectId, // Include subject_id
      'year': year,
      'price': price,
      'file_url': fileUrl,
    });
  }

  Future<void> deleteCourse(String id, String fileUrl) async {
    await _supabase.from('courses').delete().eq('id', id);
    try {
      final uri = Uri.parse(fileUrl);
      final pathParts = uri.path.split('/');
      final bucketIndex = pathParts.indexOf(_bucket);
      if (bucketIndex != -1 && bucketIndex + 1 < pathParts.length) {
        final storagePath = pathParts.sublist(bucketIndex + 1).join('/');
        await _supabase.storage.from(_bucket).remove([storagePath]);
      }
    } catch (e) {
      debugPrint('[DELETE COURSE STORAGE ERROR] $e');
    }
  }

  // ─── Purchases ──────────────────────────────────────────────────────────────

  Future<bool> isPurchased(String subjectName) async {
    final unlocked = await fetchUnlockedSubjectNames();
    return unlocked.contains(subjectName);
  }

  Future<void> purchaseCourse({
    required String subjectName,
    required String courseId,
    required String paymentId,
    required int amount,
  }) async {
    // 1. Save locally FIRST for instant unlock
    await _persistence.unlockSubject(subjectName);
    
    // Note: Supabase insert is now handled directly by PaymentService
  }

  Future<void> purchaseBundle({
    required String yearMarker,
    required String courseId,
    required String paymentId,
    required int amount,
    required List<String> subjects,
  }) async {
    // 1. Local unlock
    await _persistence.unlockAllInYear(yearMarker);

    // Note: Supabase insert is now handled directly by PaymentService
  }

  Future<List<Map<String, dynamic>>> fetchPurchases() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return [];
    try {
      final response = await _supabase
          .from('purchases')
          .select('*')
          .eq('user_id', user.id)
          .order('purchased_at', ascending: false);
      return List<Map<String, dynamic>>.from(response);
    } catch (e) {
      debugPrint('[FETCH PURCHASES ERROR] $e');
      return [];
    }
  }

  Future<Set<String>> fetchUnlockedSubjectNames() async {
    final unlocked = await _persistence.getUnlockedSubjects();

    final user = _supabase.auth.currentUser;
    if (user == null) return unlocked;

    try {
      final purchases = await fetchPurchases();
      for (final p in purchases) {
        final courseName = p['course_name'] as String? ?? '';
        final status = p['status'] as String? ?? 'active';

        // Check if purchase is expired (supports valid_until or expires_at column)
        if (status != 'active') continue;
        final expiryStr = (p['valid_until'] ?? p['expires_at']) as String?;
        if (expiryStr != null) {
          final expiry = DateTime.tryParse(expiryStr);
          if (expiry != null && DateTime.now().isAfter(expiry)) {
            continue; // Skip expired content
          }
        }

        if (courseName.isEmpty) continue;

        if (courseName.toLowerCase().contains('combo') || courseName.toLowerCase().contains('package')) {
          if (courseName.toLowerCase().contains('first') || courseName.toLowerCase().contains('year 1')) {
            unlocked.add('ALL_First Year');
            unlocked.add('ALL_Year 1');
          } else if (courseName.toLowerCase().contains('second') || courseName.toLowerCase().contains('year 2')) {
            unlocked.add('ALL_Second Year');
            unlocked.add('ALL_Year 2');
          } else if (courseName.toLowerCase().contains('final') || courseName.toLowerCase().contains('year 3') || courseName.toLowerCase().contains('year 4')) {
            unlocked.add('ALL_Final Year');
          }
        } else {
          unlocked.add(courseName);
        }
      }
      return unlocked;
    } catch (e) {
      debugPrint('[FETCH UNLOCKED ERROR] $e');
      return unlocked;
    }
  }
}
