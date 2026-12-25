import 'dart:typed_data';

class AttachmentUploadFile {
  final String fileName;
  final Uint8List bytes;

  const AttachmentUploadFile({
    required this.fileName,
    required this.bytes,
  });
}

class MaterialAttachment {
  final String name;
  final String url;
  final String storagePath;
  final String fileType;

  const MaterialAttachment({
    required this.name,
    required this.url,
    this.storagePath = '',
    this.fileType = 'file',
  });

  factory MaterialAttachment.fromJson(Map<String, dynamic> json) {
    final name = json['name'] as String? ?? json['file_name'] as String? ?? 'Attachment';
    final url = json['url'] as String? ?? json['file_url'] as String? ?? '';
    final storagePath = json['storage_path'] as String? ?? '';
    final rawType = (json['file_type'] as String? ?? '').toLowerCase();
    final inferredType = rawType.isNotEmpty ? rawType : inferTypeFromName(name.isNotEmpty ? name : url);

    return MaterialAttachment(
      name: name,
      url: url,
      storagePath: storagePath,
      fileType: inferredType,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'url': url,
      'storage_path': storagePath,
      'file_type': fileType,
    };
  }

  static String inferTypeFromName(String value) {
    final lower = value.toLowerCase();
    if (lower.endsWith('.pdf')) return 'pdf';
    if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp')) {
      return 'image';
    }
    if (lower.endsWith('.mp4') || lower.endsWith('.mkv') || lower.endsWith('.mov')) {
      return 'video';
    }
    return 'file';
  }

  bool get isPdf => fileType == 'pdf' || url.toLowerCase().contains('.pdf');
  bool get isImage =>
      fileType == 'image' ||
      url.toLowerCase().contains('.png') ||
      url.toLowerCase().contains('.jpg') ||
      url.toLowerCase().contains('.jpeg') ||
      url.toLowerCase().contains('.webp');
}

class MaterialModel {
  static const String accessFree = 'free';
  static const String accessPremium = 'premium';

  final String id;
  final String year;
  final String subject;
  final String? subjectId;  // New field
  final String fileName;    // Display name (sanitized)
  final String fileUrl;     // Public URL (legacy)
  final String storagePath; // Content path (PDF/Video)
  final String? imagePath;  // Optional thumbnail path
  final String? videoPath;  // Optional video path (for video mediaType)
  final String? mediaType;  // 'pdf' or 'video'
  final String? title;      // Custom title (e.g. "Chapter 1")
  final String accessType;  // 'free' or 'premium'
  final List<MaterialAttachment> attachments;
  final DateTime createdAt;

  MaterialModel({
    required this.id,
    required this.year,
    required this.subject,
    this.subjectId,
    required this.fileName,
    required this.fileUrl,
    required this.storagePath,
    this.imagePath,
    this.videoPath,
    this.mediaType,
    this.title,
    this.accessType = accessPremium,
    this.attachments = const [],
    required this.createdAt,
  });

  bool get isFree => accessType == accessFree;
  bool get isPremium => accessType != accessFree;

  factory MaterialModel.fromJson(Map<String, dynamic> json) {
    final rawAccess = (json['access_type'] as String?)?.toLowerCase().trim();
    final isFreeFlag = json['is_free'] == true || rawAccess == accessFree;
    final resolvedAccess = isFreeFlag ? accessFree : accessPremium;

    final rawAttachments = json['attachments'];
    final parsedAttachments = <MaterialAttachment>[];
    if (rawAttachments is List) {
      for (final item in rawAttachments) {
        if (item is Map<String, dynamic>) {
          parsedAttachments.add(MaterialAttachment.fromJson(item));
        } else if (item is Map) {
          parsedAttachments.add(MaterialAttachment.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    return MaterialModel(
      id:          json['id'] as String? ?? '',
      year:        json['year'] as String? ?? 'Year 1',
      subject:     json['subject'] as String? ?? 'General',
      subjectId:   json['subject_id'] as String?,
      fileName:    json['file_name'] as String? ?? '',
      fileUrl:     json['file_url'] as String? ?? '',
      storagePath: json['storage_path'] as String? ?? '',
      imagePath:   json['image_path'] as String?,
      videoPath:   json['video_path'] as String?,
      mediaType:   json['media_type'] as String? ?? 'pdf',
      title:       json['title'] as String?,
      accessType:  resolvedAccess,
      attachments: parsedAttachments,
      createdAt:   json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id':           id,
      'year':         year,
      'subject':      subject,
      'subject_id':   subjectId,
      'file_name':    fileName,
      'file_url':     fileUrl,
      'storage_path': storagePath,
      'image_path':   imagePath,
      'video_path':   videoPath,
      'media_type':   mediaType,
      'title':        title,
      'access_type':  accessType,
      'attachments':  attachments.map((a) => a.toJson()).toList(),
      'created_at':   createdAt.toIso8601String(),
    };
  }


  /// Returns the most reliable public URL for the primary content.
  String get resolvedUrl {
    if (mediaType == 'video') {
      if (videoPath != null && videoPath!.isNotEmpty) return videoPath!;
      if (fileUrl.isNotEmpty) return fileUrl;
    }
    if (fileUrl.isNotEmpty) return fileUrl;
    if (storagePath.isNotEmpty) return storagePath;
    return '';
  }

  /// Returns the thumbnail URL if available.
  String? get resolvedThumbnailUrl => imagePath;
}
