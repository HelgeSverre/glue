enum ShareEntryKind {
  user,
  assistant,
  toolCall,
  toolResult,
  subagentGroup,
  subagentMessage,
}

class ShareImageAttachment {
  const ShareImageAttachment({
    required this.name,
    required this.mimeType,
    this.bytes,
    this.width,
    this.height,
    this.dataUri,
  });

  final String name;
  final String mimeType;
  final int? bytes;
  final int? width;
  final int? height;

  /// Self-contained RFC 2397 `data:<mime>;base64,...` URI when the attachment
  /// blob was readable at export time, or `null` when unavailable.
  final String? dataUri;
}

class ShareEntry {
  final int index;
  final ShareEntryKind kind;
  final String text;
  final List<ShareImageAttachment> images;
  final String? toolName;
  final Map<String, dynamic>? toolArguments;
  final String? subagentId;
  final int nestingLevel;
  final List<ShareEntry> children;

  const ShareEntry({
    required this.index,
    required this.kind,
    required this.text,
    this.images = const [],
    this.toolName,
    this.toolArguments,
    this.subagentId,
    this.nestingLevel = 0,
    this.children = const [],
  });
}

class ShareTranscript {
  final List<ShareEntry> entries;

  const ShareTranscript({required this.entries});
}
