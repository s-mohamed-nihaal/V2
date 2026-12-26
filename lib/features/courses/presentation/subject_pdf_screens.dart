import 'package:unani_academy/core/constants/purchase_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:unani_academy/core/theme/app_theme.dart';
import 'package:unani_academy/core/widgets/premium_image.dart';
import 'package:unani_academy/features/courses/data/course_repository.dart';
import 'package:unani_academy/features/courses/data/material_model.dart';
import 'package:unani_academy/features/profile/data/downloads_repository.dart';

/// Displays free PDFs and attachments for a subject without requiring payment.
class FreePdfScreen extends ConsumerWidget {
  final String year;
  final String subject;
  final String? subjectId;
  final String? materialId;
  final MaterialModel? initialMaterial;

  const FreePdfScreen({
    super.key,
    required this.year,
    required this.subject,
    this.subjectId,
    this.materialId,
    this.initialMaterial,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queryKey = (
      year: year,
      subject: subject,
      subjectId: subjectId,
      courseId: null,
    );
    final freeAsync = ref.watch(freeMaterialsBySubjectProvider(queryKey));

    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      appBar: AppBar(
        title: Text('$subject • Free PDFs', style: const TextStyle(fontWeight: FontWeight.bold)),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => ref.invalidate(freeMaterialsBySubjectProvider(queryKey)),
          ),
        ],
      ),
      body: freeAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _PdfErrorState(
          message: 'Failed to load free PDFs. Please check your connection.',
          onRetry: () => ref.invalidate(freeMaterialsBySubjectProvider(queryKey)),
        ),
        data: (materials) {
          List<MaterialModel> visible = materials;
          if (materialId != null && materialId!.isNotEmpty) {
            final matching = materials.where((m) => m.id == materialId).toList();
            if (matching.isNotEmpty) {
              visible = matching;
            } else if (initialMaterial != null && initialMaterial!.isFree) {
              visible = [initialMaterial!];
            }
          }

          if (visible.isEmpty) {
            return const _PdfEmptyState(
              title: 'No free PDFs found.',
              subtitle: 'Free PDFs and attachments added by admin will appear here.',
            );
          }

          return _SubjectPdfListBody(
            subject: subject,
            materials: visible,
            isPremium: false,
          );
        },
      ),
    );
  }
}

/// Displays premium PDFs and attachments for a subject.
/// Access is strictly enforced in code via verified payment check before any
/// premium content is fetched or rendered.
class PremiumPdfScreen extends ConsumerWidget {
  final String year;
  final String subject;
  final String? subjectId;
  final Map<String, dynamic>? course;

  const PremiumPdfScreen({
    super.key,
    required this.year,
    required this.subject,
    this.subjectId,
    this.course,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final courseId = course?['id'] as String?;
    final queryKey = (
      year: year,
      subject: subject,
      subjectId: subjectId,
      courseId: courseId,
    );

    final accessAsync = ref.watch(verifiedPremiumAccessProvider(queryKey));

    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      appBar: AppBar(
        title: Text('$subject • Premium PDFs', style: const TextStyle(fontWeight: FontWeight.bold)),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              ref.invalidate(verifiedPremiumAccessProvider(queryKey));
              ref.invalidate(premiumMaterialsBySubjectProvider(queryKey));
            },
          ),
        ],
      ),
      body: accessAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => _PremiumAccessLockedView(
          year: year,
          subject: subject,
          subjectId: subjectId,
          course: course,
          onRetryVerification: () => ref.invalidate(verifiedPremiumAccessProvider(queryKey)),
        ),
        data: (hasVerifiedAccess) {
          // Enforce access check in code, not only in the UI.
          if (!hasVerifiedAccess) {
            return _PremiumAccessLockedView(
              year: year,
              subject: subject,
              subjectId: subjectId,
              course: course,
              onRetryVerification: () => ref.invalidate(verifiedPremiumAccessProvider(queryKey)),
            );
          }

          final premiumAsync = ref.watch(premiumMaterialsBySubjectProvider(queryKey));
          return premiumAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) {
              if (e is PremiumAccessDeniedException) {
                return _PremiumAccessLockedView(
                  year: year,
                  subject: subject,
                  subjectId: subjectId,
                  course: course,
                  onRetryVerification: () {
                    ref.invalidate(verifiedPremiumAccessProvider(queryKey));
                    ref.invalidate(premiumMaterialsBySubjectProvider(queryKey));
                  },
                );
              }
              return _PdfErrorState(
                message: 'Failed to load premium PDFs. Please check your connection.',
                onRetry: () => ref.invalidate(premiumMaterialsBySubjectProvider(queryKey)),
              );
            },
            data: (materials) {
              if (materials.isEmpty) {
                return const _PdfEmptyState(
                  title: 'No premium PDFs found yet.',
                  subtitle: 'Premium PDFs and attachments uploaded by admin will appear here.',
                );
              }
              return _SubjectPdfListBody(
                subject: subject,
                materials: materials,
                isPremium: true,
              );
            },
          );
        },
      ),
    );
  }
}

class _PremiumAccessLockedView extends StatelessWidget {
  final String year;
  final String subject;
  final String? subjectId;
  final Map<String, dynamic>? course;
  final VoidCallback onRetryVerification;

  const _PremiumAccessLockedView({
    required this.year,
    required this.subject,
    this.subjectId,
    this.course,
    required this.onRetryVerification,
  });

  @override
  Widget build(BuildContext context) {
    final isSignedIn = Supabase.instance.client.auth.currentUser != null;
    final courseId = (course?['id'] as String?)?.isNotEmpty == true
        ? course!['id'] as String
        : (subjectId ?? subject);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.accentColor.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.lock_rounded,
                size: 52,
                color: AppTheme.accentColor,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Premium Content Locked',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              !canPurchase
                  ? (isSignedIn
                      ? 'This content is not included in your account.'
                      : 'Please sign in to view your content.')
                  : isSignedIn
                  ? 'A verified payment is required to access premium PDFs and attachments for $subject.'
                  : 'Please sign in and complete payment to access premium PDFs for $subject.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            if (canPurchase || !isSignedIn) SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  if (!isSignedIn) {
                    context.push('/login');
                    return;
                  }
                  final payload = <String, dynamic>{
                    ...?course,
                    'id': courseId,
                    'title': course?['title'] ?? '$subject Notes',
                    'subject': subject,
                    'subject_id': subjectId ?? course?['subject_id'],
                    'year': year,
                    'price': course?['price'] ?? 0,
                    'file_url': course?['file_url'] ?? '',
                    'redirect_to_premium_pdfs': true,
                  };
                  context.pushReplacement(
                    '/course_detail/${Uri.encodeComponent(courseId)}',
                    extra: payload,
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
                icon: Icon(isSignedIn ? Icons.payment_rounded : Icons.login_rounded),
                label: Text(
                  isSignedIn ? 'Unlock Premium Content' : 'Sign In to Continue',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: onRetryVerification,
              child: const Text(canPurchase ? 'Re-check Payment Status' : 'Refresh'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubjectPdfListBody extends ConsumerWidget {
  final String subject;
  final List<MaterialModel> materials;
  final bool isPremium;

  const _SubjectPdfListBody({
    required this.subject,
    required this.materials,
    required this.isPremium,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      physics: const BouncingScrollPhysics(),
      itemCount: materials.length,
      itemBuilder: (context, index) => _buildMaterialCard(context, ref, materials[index]),
    );
  }

  Widget _buildMaterialCard(
    BuildContext context,
    WidgetRef ref,
    MaterialModel material,
  ) {
    final isVideo = material.mediaType == 'video' ||
        material.resolvedUrl.toLowerCase().contains('.mp4');
    final displayTitle = (material.title != null && material.title!.trim().isNotEmpty)
        ? material.title!
        : material.fileName.replaceAll('_', ' ');
    final badgeColor = isPremium ? AppTheme.accentColor : Colors.green;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.grey.shade100),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: const EdgeInsets.all(12),
            leading: PremiumImage(
              imageUrl: material.resolvedThumbnailUrl ?? '',
              width: 58,
              height: 58,
              borderRadius: 12,
              fallbackIcon: isVideo
                  ? Icons.play_circle_fill_rounded
                  : Icons.picture_as_pdf_rounded,
            ),
            title: Text(
              displayTitle,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      isPremium ? 'PREMIUM' : 'FREE',
                      style: TextStyle(
                        color: badgeColor,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    isVideo ? Icons.play_circle_outline_rounded : Icons.description_outlined,
                    size: 14,
                    color: Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isVideo ? 'Video Lecture' : 'PDF Document',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(
                    Icons.cloud_download_outlined,
                    color: Colors.blueAccent,
                    size: 20,
                  ),
                  onPressed: () async {
                    await ref.read(downloadsRepositoryProvider).addDownload({
                      'id': material.id,
                      'title': displayTitle,
                      'subject': subject,
                      'year': material.year,
                      'url': material.resolvedUrl,
                      'file_url': material.resolvedUrl,
                      'file_name': material.fileName,
                      'media_type': material.mediaType ?? 'pdf',
                      'storage_path': material.storagePath,
                      'access_type': material.accessType,
                    });
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Saved to My Downloads'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                ),
                const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: Colors.grey),
              ],
            ),
            onTap: () => context.push('/file_viewer', extra: material),
          ),
          if (material.attachments.isNotEmpty) ...[
            Divider(height: 1, color: Colors.grey.shade100),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Attachments (${material.attachments.length})',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...material.attachments.map(
                    (att) => _buildAttachmentTile(context, material, att),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAttachmentTile(
    BuildContext context,
    MaterialModel parentMaterial,
    MaterialAttachment att,
  ) {
    final icon = att.isPdf
        ? Icons.picture_as_pdf_rounded
        : (att.isImage ? Icons.image_rounded : Icons.attach_file_rounded);
    final iconColor = att.isPdf
        ? Colors.redAccent
        : (att.isImage ? Colors.teal : AppTheme.primaryColor);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: ListTile(
        dense: true,
        leading: Icon(icon, color: iconColor, size: 20),
        title: Text(
          att.name,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.open_in_new_rounded, size: 16, color: Colors.grey),
        onTap: () => _openAttachment(context, parentMaterial, att),
      ),
    );
  }

  Future<void> _openAttachment(
    BuildContext context,
    MaterialModel parentMaterial,
    MaterialAttachment att,
  ) async {
    if (att.isPdf) {
      final attachmentMaterial = MaterialModel(
        id: '${parentMaterial.id}_${att.name}',
        year: parentMaterial.year,
        subject: parentMaterial.subject,
        subjectId: parentMaterial.subjectId,
        fileName: att.name,
        fileUrl: att.url,
        storagePath: att.storagePath,
        mediaType: 'pdf',
        title: att.name,
        accessType: parentMaterial.accessType,
        createdAt: parentMaterial.createdAt,
      );
      context.push('/file_viewer', extra: attachmentMaterial);
      return;
    }

    if (att.isImage) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBar(
                title: Text(att.name, overflow: TextOverflow.ellipsis),
                automaticallyImplyLeading: false,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              Flexible(
                child: InteractiveViewer(
                  child: Image.network(
                    att.url,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Could not load image attachment.'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      return;
    }

    final uri = Uri.tryParse(att.url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open attachment.')),
      );
    }
  }
}

class _PdfEmptyState extends StatelessWidget {
  final String title;
  final String subtitle;

  const _PdfEmptyState({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.folder_open_rounded, size: 80, color: Colors.grey[300]),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(
                color: Colors.grey,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: const TextStyle(color: Colors.grey, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _PdfErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _PdfErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 48),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryColor,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
