import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/toast_provider.dart';
import '../theme/cadenza_theme.dart';
import 'glass_surface.dart';

class CadenzaToastOverlay extends ConsumerWidget {
  final double bottomOffset;
  const CadenzaToastOverlay({super.key, required this.bottomOffset});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(toastProvider);
    final accent = ref.watch(themeSettingsProvider).accent;

    return Positioned(
      left: 28,
      right: 28,
      bottom: bottomOffset,
      child: IgnorePointer(
        ignoring: toast == null,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.35), end: Offset.zero)
                  .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
              child: child,
            ),
          ),
          child: toast == null
              ? const SizedBox.shrink()
              : Center(
                  key: ValueKey(toast.id),
                  child: GlassSurface(
                    borderRadius: 16,
                    forceBlur: true,
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 10, 11),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: toast.isError ? const Color(0xFFEF4444) : accent,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Icon(
                                  toast.isError ? Icons.priority_high_rounded : Icons.check_rounded,
                                  size: 14,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  toast.text,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              GestureDetector(
                                onTap: () => ref.read(toastProvider.notifier).dismiss(),
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.12),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.close_rounded, size: 13, color: Colors.white),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          left: 10,
                          right: 10,
                          bottom: 0,
                          child: TweenAnimationBuilder<double>(
                            key: ValueKey('bar-${toast.id}'),
                            tween: Tween(begin: 1.0, end: 0.0),
                            duration: toast.duration,
                            builder: (_, v, _) => ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: v,
                                minHeight: 2.2,
                                backgroundColor: Colors.transparent,
                                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
