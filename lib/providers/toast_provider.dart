import 'dart:async';
import 'dart:collection';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../widgets/cadenza_badges.dart';

enum CadenzaToastKind {
  standard,
  error,
  badgeUnlocked,
}

class ToastMessage {
  final int id;
  final String text;
  final bool isError;
  final CadenzaBadge? badge;
  final CadenzaToastKind kind;
  final DateTime createdAt;
  final Duration duration;

  const ToastMessage({
    required this.id,
    required this.text,
    this.isError = false,
    this.badge,
    CadenzaToastKind? kind,
    required this.createdAt,
    this.duration = const Duration(seconds: 3),
  }) : kind = kind ??
            (badge != null
                ? CadenzaToastKind.badgeUnlocked
                : (isError ? CadenzaToastKind.error : CadenzaToastKind.standard));

  bool get isBadgeUnlock => kind == CadenzaToastKind.badgeUnlocked && badge != null;
}

typedef CadenzaToastState = ToastMessage;

class ToastController extends Notifier<ToastMessage?> {
  Timer? _timer;
  Timer? _queueGapTimer;
  final Queue<ToastMessage> _queue = Queue<ToastMessage>();
  int _seq = 0;

  @override
  ToastMessage? build() {
    ref.onDispose(() {
      _timer?.cancel();
      _queueGapTimer?.cancel();
      _queue.clear();
    });
    return null;
  }

  void show(
    String text, {
    bool isError = false,
    Duration duration = const Duration(seconds: 3),
  }) {
    final msg = ToastMessage(
      id: ++_seq,
      text: text,
      isError: isError,
      kind: isError ? CadenzaToastKind.error : CadenzaToastKind.standard,
      createdAt: DateTime.now(),
      duration: duration,
    );

    // Don't interrupt an active achievement celebration — queue behind it.
    if (state != null && state!.isBadgeUnlock) {
      _queue.addLast(msg);
      return;
    }

    _present(msg);
  }

  void showBadgeUnlocked(
    CadenzaBadge badge, {
    Duration duration = const Duration(milliseconds: 4200),
  }) {
    // Deduplicate if the same badge is already displayed or queued.
    if (state?.badge?.id == badge.id || _queue.any((m) => m.badge?.id == badge.id)) {
      return;
    }
    final msg = ToastMessage(
      id: ++_seq,
      text: badge.title,
      badge: badge,
      kind: CadenzaToastKind.badgeUnlocked,
      createdAt: DateTime.now(),
      duration: duration,
    );

    if (state == null && _queueGapTimer == null) {
      _present(msg);
    } else {
      _queue.addLast(msg);
    }
  }

  void _present(ToastMessage msg) {
    _timer?.cancel();
    _queueGapTimer?.cancel();
    _queueGapTimer = null;
    state = msg;
    _timer = Timer(msg.duration, () {
      if (state?.id == msg.id) {
        _completeCurrent();
      }
    });
  }

  void _completeCurrent() {
    _timer?.cancel();
    _timer = null;
    state = null;
    if (_queue.isNotEmpty) {
      _queueGapTimer?.cancel();
      _queueGapTimer = Timer(const Duration(milliseconds: 220), () {
        _queueGapTimer = null;
        if (_queue.isNotEmpty && state == null) {
          _present(_queue.removeFirst());
        }
      });
    }
  }

  void dismiss() {
    _completeCurrent();
  }
}

final toastProvider = NotifierProvider<ToastController, ToastMessage?>(ToastController.new);
