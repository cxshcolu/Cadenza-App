import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ToastMessage {
  final int id;
  final String text;
  final bool isError;
  final DateTime createdAt;
  final Duration duration;

  const ToastMessage({
    required this.id,
    required this.text,
    this.isError = false,
    required this.createdAt,
    this.duration = const Duration(seconds: 3),
  });
}

class ToastController extends Notifier<ToastMessage?> {
  Timer? _timer;
  int _seq = 0;

  @override
  ToastMessage? build() => null;

  void show(String text, {bool isError = false, Duration duration = const Duration(seconds: 3)}) {
    _timer?.cancel();
    final msg = ToastMessage(
      id: ++_seq,
      text: text,
      isError: isError,
      createdAt: DateTime.now(),
      duration: duration,
    );
    state = msg;
    _timer = Timer(duration, () {
      if (state?.id == msg.id) {
        state = null;
      }
    });
  }

  void dismiss() {
    _timer?.cancel();
    state = null;
  }
}

final toastProvider = NotifierProvider<ToastController, ToastMessage?>(ToastController.new);
