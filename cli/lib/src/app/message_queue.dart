import 'dart:collection';

import 'package:glue_core/glue_core.dart';

/// A follow-up user message queued while the agent is busy streaming or
/// running tools, to be dispatched FIFO once the active turn finishes.
class QueuedMessage {
  const QueuedMessage({
    required this.text,
    this.images = const [],
    this.imageLabels = const [],
  });

  factory QueuedMessage.fromPending(
    String text,
    List<({ImagePart part, String label})> pending,
  ) => QueuedMessage(
    text: text,
    images: [for (final item in pending) item.part],
    imageLabels: [for (final item in pending) item.label],
  );

  /// Raw prompt text typed by the user.
  final String text;

  /// Out-of-band image attachments captured when this message was queued
  /// (for example via `/paste`).
  final List<ImagePart> images;

  /// Display labels aligned with [images] (for example `'clipboard.png'`).
  final List<String> imageLabels;

  /// Zipped `(part, label)` view ready for prompt submission.
  List<({ImagePart part, String label})> get attachments => [
    for (var i = 0; i < images.length; i++)
      (
        part: images[i],
        label: i < imageLabels.length ? imageLabels[i] : 'image',
      ),
  ];
}

/// FIFO queue of pending follow-up prompts waiting for the active turn to
/// settle back to idle.
class FollowUpQueue {
  static const int _maxPreviewChars = 60;

  final Queue<QueuedMessage> _items = Queue<QueuedMessage>();

  /// Appends [message] to the back of the queue.
  void enqueue(QueuedMessage message) => _items.addLast(message);

  /// Removes and returns the oldest queued message, or `null` when empty.
  QueuedMessage? dequeue() => _items.isEmpty ? null : _items.removeFirst();

  /// Removes and returns the most recently queued message, or `null` when
  /// empty.
  QueuedMessage? removeLast() => _items.isEmpty ? null : _items.removeLast();

  /// Removes all queued messages.
  void clear() => _items.clear();

  /// Number of pending follow-up messages.
  int get length => _items.length;

  bool get isEmpty => _items.isEmpty;

  bool get isNotEmpty => _items.isNotEmpty;

  /// Unmodifiable FIFO snapshot of all queued messages.
  List<QueuedMessage> get items => List<QueuedMessage>.unmodifiable(_items);

  /// Formats a subtle single-line transcript notice matching Glue's `· `
  /// metadata convention, e.g. `· Queued follow-up (1 pending): check tests`.
  String formatQueuedNotice([QueuedMessage? message]) {
    final target = message ?? (_items.isEmpty ? null : _items.last);
    final header = '· Queued follow-up ($length pending)';
    if (target == null) return header;

    final collapsed = target.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final preview = collapsed.length <= _maxPreviewChars
        ? collapsed
        : '${collapsed.substring(0, _maxPreviewChars - 1).trimRight()}…';
    final imageSuffix = target.images.isEmpty
        ? ''
        : ' (+${target.images.length} img)';

    if (preview.isEmpty) return '$header$imageSuffix';
    return '$header: $preview$imageSuffix';
  }
}
