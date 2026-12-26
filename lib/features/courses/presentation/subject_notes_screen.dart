import 'package:unani_academy/core/constants/purchase_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:unani_academy/core/constants/app_data.dart';
import 'package:unani_academy/core/theme/app_theme.dart';
import 'package:unani_academy/core/widgets/premium_image.dart';
import 'package:unani_academy/features/courses/data/course_model.dart';
import 'package:unani_academy/features/courses/data/course_repository.dart';
import 'package:unani_academy/features/courses/data/material_model.dart';

class SubjectNotesScreen extends ConsumerWidget {
  final String year;
  final String subject;
  final String? subjectId;
  final Map<String, dynamic>? course;
  final String? imageUrl;

  const SubjectNotesScreen({
    super.key,
    required this.year,
    required this.subject,
    this.subjectId,
    this.course,
    this.imageUrl,
  });

  Course _resolveCourse(List<Course> yearCourses) {
    if (course != null && course!.isNotEmpty) {
      return Course.fromJson({
        'id': course!['id'] ?? subjectId ?? subject,
        'title': course!['title'] ?? '$subject Notes',
        'subject': course!['subject'] ?? subject,
        'subject_id': course!['subject_id'] ?? subjectId,
        'price': course!['price'] ?? 0,
        'year': course!['year'] ?? year,
        'file_url': course!['file_url'] ?? '',
        'created_at': course!['created_at'] ?? DateTime.now().toIso8601String(),
      });
    }

    final normalizedSubject = subject.toLowerCase().replaceAll('notes', '').trim();
    for (final c in yearCourses) {
      if (subjectId != null &&
          subjectId!.isNotEmpty &&
          c.subjectId?.toLowerCase() == subjectId!.toLowerCase()) {
        return c;
      }
      final cName = (c.subject ?? c.title).toLowerCase().replaceAll('notes', '').trim();
      if (cName == normalizedSubject) {
        return c;
      }
    }

    final fallbackStatic = AppData.getSubjectsByYear(year).where((s) {
      if (subjectId != null && s.id == subjectId) return true;
      return s.name.toLowerCase().trim() == normalizedSubject;
    }).firstOrNull;

    return Course(
      id: fallbackStatic?.id ?? subjectId ?? subject,
      title: '$subject Notes',
      subject: subject,
      subjectId: fallbackStatic?.id ?? subjectId,
      price: (fallbackStatic?.price ?? 0).toDouble(),
      year: year,
      fileUrl: '',
      createdAt: DateTime.now(),
    );
  }

  String _resolveImageUrl() {
    if (imageUrl != null && imageUrl!.isNotEmpty) return imageUrl!;
    final normalizedSubject = subject.toLowerCase().replaceAll('notes', '').trim();
    final staticList = AppData.curriculum[year];
    if (staticList == null || staticList.isEmpty) return '';
    for (final s in staticList) {
      if (subjectId != null && s.id == subjectId) return s.imageUrl;
      if (s.name.toLowerCase().trim() == normalizedSubject) return s.imageUrl;
    }
    return '';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final yearCourses = ref.watch(coursesByYearProvider(year)).valueOrNull ?? const <Course>[];
    final resolvedCourse = _resolveCourse(yearCourses);

    final queryKey = (
      year: year,
      subject: subject,
      subjectId: subjectId ?? resolvedCourse.subjectId,
      courseId: resolvedCourse.id,
    );

    final freeMaterialsAsync = ref.watch(freeMaterialsBySubjectProvider(queryKey));
    final premiumAccessAsync = ref.watch(verifiedPremiumAccessProvider(queryKey));

    void refreshAll() {
      ref.invalidate(freeMaterialsBySubjectProvider(queryKey));
      ref.invalidate(verifiedPremiumAccessProvider(queryKey));
    }

    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      appBar: AppBar(
        title: Text(subject, style: const TextStyle(fontWeight: FontWeight.bold)),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: refreshAll,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => refreshAll(),
        child: ListView(
          padding: const EdgeInsets.all(20),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          children: [
            _buildSubjectHeader(),
            const SizedBox(height: 24),

            // 1. Free Content Section (First)
            _buildSectionHeader(
              title: 'Free Content',
              badgeLabel: 'FREE',
              badgeColor: Colors.green,
              icon: Icons.menu_book_rounded,
            ),
            const SizedBox(height: 12),
            freeMaterialsAsync.when(
              loading: () => const _SectionLoadingCard(),
              error: (e, _) => _buildErrorCard(
                message: 'Failed to load free notes.',
                onRetry: () => ref.invalidate(freeMaterialsBySubjectProvider(queryKey)),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return _buildEmptyFreeCard();
                }
                return Column(
                  children: items
                      .map((item) => _buildFreeNoteItemCard(context, item))
                      .toList(),
                );
              },
            ),

            const SizedBox(height: 28),

            // 2. Premium Content Section (Below Free Content)
            _buildSectionHeader(
              title: 'Premium Content',
              badgeLabel: 'PREMIUM',
              badgeColor: AppTheme.accentColor,
              icon: Icons.workspace_premium_rounded,
            ),
            const SizedBox(height: 12),
            premiumAccessAsync.when(
              loading: () => const _SectionLoadingCard(),
              error: (_, _) => _buildLockedPremiumCard(context, resolvedCourse),
              data: (hasAccess) {
                if (hasAccess) {
                  return _buildUnlockedPremiumCard(context, resolvedCourse);
                }
                return _buildLockedPremiumCard(context, resolvedCourse);
              },
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildSubjectHeader() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: AppTheme.primaryGradient,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryColor.withValues(alpha: 0.25),
            blurRadius: 15,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          PremiumImage(
            imageUrl: _resolveImageUrl(),
            width: 68,
            height: 68,
            borderRadius: 14,
            fallbackIcon: Icons.menu_book_rounded,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subject,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    year,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader({
    required String title,
    required String badgeLabel,
    required Color badgeColor,
    required IconData icon,
  }) {
    return Row(
      children: [
        Icon(icon, color: badgeColor, size: 22),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: AppTheme.textPrimaryColor,
          ),
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            badgeLabel,
            style: TextStyle(
              color: badgeColor,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFreeNoteItemCard(BuildContext context, MaterialModel item) {
    final displayTitle = (item.title != null && item.title!.trim().isNotEmpty)
        ? item.title!
        : item.fileName.replaceAll('_', ' ');
    final attCount = item.attachments.length;
    final subtitleText = attCount > 0
        ? 'Free PDF • $attCount attachment${attCount == 1 ? '' : 's'}'
        : 'Free PDF Document';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade100),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        leading: PremiumImage(
          imageUrl: item.resolvedThumbnailUrl ?? '',
          width: 52,
          height: 52,
          borderRadius: 12,
          fallbackIcon: Icons.picture_as_pdf_rounded,
        ),
        title: Text(
          displayTitle,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            subtitleText,
            style: TextStyle(color: Colors.green.shade700, fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ),
        trailing: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: AppTheme.primaryColor.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.arrow_forward_rounded,
            size: 20,
            color: AppTheme.primaryColor,
          ),
        ),
        onTap: () {
          context.push(
            '/free_pdfs',
            extra: {
              'year': year,
              'subject': subject,
              'subject_id': subjectId ?? item.subjectId,
              'material': item.toJson(),
              'material_id': item.id,
            },
          );
        },
      ),
    );
  }

  Widget _buildEmptyFreeCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.folder_open_rounded, color: Colors.grey.shade400, size: 32),
          const SizedBox(width: 14),
          const Expanded(
            child: Text(
              'No free notes uploaded for this subject yet.',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLockedPremiumCard(BuildContext context, Course resolvedCourse) {
    final priceInt = resolvedCourse.price.toInt();
    final buttonText = priceInt > 0
        ? 'Unlock Premium — ₹$priceInt'
        : 'Unlock Premium Notes';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.accentColor.withValues(alpha: 0.25)),
        boxShadow: [
          BoxShadow(
            color: AppTheme.accentColor.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.accentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.lock_outline_rounded,
                  color: AppTheme.accentColor,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$subject Premium Notes',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: AppTheme.textPrimaryColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Complete PDFs, attachments & exam revision notes',
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (!canPurchase)
            Text(
              'This content is not included in your account.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              textAlign: TextAlign.center,
            )
          else
          Container(
            decoration: BoxDecoration(
              gradient: AppTheme.accentGradient,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.accentColor.withValues(alpha: 0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ElevatedButton.icon(
              onPressed: () {
                final coursePayload = <String, dynamic>{
                  ...resolvedCourse.toJson(),
                  'subject': subject,
                  'subject_id': subjectId ?? resolvedCourse.subjectId,
                  'year': year,
                  'redirect_to_premium_pdfs': true,
                };
                context.push(
                  '/course_detail/${Uri.encodeComponent(resolvedCourse.id)}',
                  extra: coursePayload,
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.shopping_bag_outlined),
              label: Text(
                buttonText,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUnlockedPremiumCard(BuildContext context, Course resolvedCourse) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.green.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: Colors.green.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.verified_rounded,
                  color: Colors.green,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Premium Unlocked',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: Colors.green,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Access all premium PDFs & attachments for $subject',
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () {
              context.push(
                '/premium_pdfs',
                extra: {
                  'year': year,
                  'subject': subject,
                  'subject_id': subjectId ?? resolvedCourse.subjectId,
                  'course': resolvedCourse.toJson(),
                },
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.accentColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.arrow_forward_rounded),
            label: const Text(
              'Open Premium PDFs',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorCard({
    required String message,
    required VoidCallback onRetry,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.red.shade100),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.red),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: const TextStyle(fontSize: 13))),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class _SectionLoadingCard extends StatelessWidget {
  const _SectionLoadingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 88,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Center(child: CircularProgressIndicator()),
    );
  }
}
