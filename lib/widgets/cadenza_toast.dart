import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/toast_provider.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_badges.dart';
import 'glass_surface.dart';

class CadenzaToastOverlay extends ConsumerStatefulWidget {
  final double bottomOffset;
  const CadenzaToastOverlay({super.key, this.bottomOffset = 0});

  @override
  ConsumerState<CadenzaToastOverlay> createState() => _CadenzaToastOverlayState();
}

class _CadenzaToastOverlayState extends ConsumerState<CadenzaToastOverlay> {
  double _dragOffsetY = 0.0;

  @override
  Widget build(BuildContext context) {
    ref.listen<ToastMessage?>(toastProvider, (prev, next) {
      if (next != null && next.id != prev?.id) {
        if (_dragOffsetY != 0.0) {
          setState(() => _dragOffsetY = 0.0);
        }
        if (next.isBadgeUnlock) {
          HapticFeedback.mediumImpact();
        }
      }
    });

    final toast = ref.watch(toastProvider);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final topInset = MediaQuery.paddingOf(context).top;

    return Positioned(
      top: topInset + 10,
      left: 16,
      right: 16,
      child: RepaintBoundary(
        child: IgnorePointer(
          ignoring: toast == null,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            reverseDuration: const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) {
              return Stack(
                alignment: Alignment.topCenter,
                children: <Widget>[
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              );
            },
            transitionBuilder: (child, anim) {
              final slide = Tween<Offset>(
                begin: const Offset(0, -1.15),
                end: Offset.zero,
              ).animate(anim);
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: slide,
                  child: child,
                ),
              );
            },
            child: toast == null
                ? const SizedBox.shrink(key: ValueKey('toast-empty'))
                : GestureDetector(
                    key: ValueKey(toast.id),
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: (details) {
                      final nextY = (_dragOffsetY + details.delta.dy).clamp(-72.0, 14.0);
                      if (nextY != _dragOffsetY) {
                        setState(() => _dragOffsetY = nextY);
                      }
                    },
                    onVerticalDragEnd: (details) {
                      final velocityY = details.primaryVelocity ?? 0.0;
                      if (_dragOffsetY < -22 || velocityY < -260) {
                        HapticFeedback.lightImpact();
                        setState(() => _dragOffsetY = 0.0);
                        ref.read(toastProvider.notifier).dismiss();
                      } else {
                        setState(() => _dragOffsetY = 0.0);
                      }
                    },
                    onVerticalDragCancel: () => setState(() => _dragOffsetY = 0.0),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      transform: Matrix4.translationValues(0, _dragOffsetY, 0),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: toast.isBadgeUnlock
                            ? _BadgeUnlockBanner(
                                toast: toast,
                                badge: toast.badge!,
                                onDismiss: () => ref.read(toastProvider.notifier).dismiss(),
                                onTap: () {
                                  final b = toast.badge!;
                                  ref.read(toastProvider.notifier).dismiss();
                                  showCadenzaBadgeDetail(context, b);
                                },
                              )
                            : _StandardToastPill(
                                toast: toast,
                                accent: accent,
                                onDismiss: () => ref.read(toastProvider.notifier).dismiss(),
                              ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _StandardToastPill extends StatelessWidget {
  final ToastMessage toast;
  final Color accent;
  final VoidCallback onDismiss;

  const _StandardToastPill({
    required this.toast,
    required this.accent,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final badgeColor = toast.isError ? const Color(0xFFEF4444) : accent;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.34),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: badgeColor.withValues(alpha: 0.14),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: GlassSurface(
          borderRadius: 18,
          forceBlur: true,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: badgeColor.withValues(alpha: 0.55),
                          width: 1.0,
                        ),
                      ),
                      child: Icon(
                        toast.isError ? Icons.priority_high_rounded : Icons.check_rounded,
                        size: 14,
                        color: badgeColor,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        toast.text,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: const TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.1,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: onDismiss,
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          size: 13,
                          color: Colors.white.withValues(alpha: 0.78),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 14,
                right: 14,
                bottom: 0,
                child: TweenAnimationBuilder<double>(
                  key: ValueKey('std-bar-${toast.id}'),
                  tween: Tween(begin: 1.0, end: 0.0),
                  duration: toast.duration,
                  builder: (_, v, _) => ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: v,
                      minHeight: 2.0,
                      backgroundColor: Colors.transparent,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        badgeColor.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BadgeUnlockBanner extends StatefulWidget {
  final ToastMessage toast;
  final CadenzaBadge badge;
  final VoidCallback onDismiss;
  final VoidCallback onTap;

  const _BadgeUnlockBanner({
    required this.toast,
    required this.badge,
    required this.onDismiss,
    required this.onTap,
  });

  @override
  State<_BadgeUnlockBanner> createState() => _BadgeUnlockBannerState();
}

class _BadgeUnlockBannerState extends State<_BadgeUnlockBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat();

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final badge = widget.badge;
    final tierColor = badge.tier.color;
    final glowColor = badge.tint;

    return GestureDetector(
      onTap: widget.onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: AnimatedBuilder(
          animation: _shimmerCtrl,
          builder: (context, child) {
            final t = _shimmerCtrl.value;
            final sweepBegin = Alignment(-2.2 + 4.4 * t, -0.6);
            final sweepEnd = Alignment(-0.8 + 4.4 * t, 0.6);
            return Container(
              padding: const EdgeInsets.all(1.4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: LinearGradient(
                  begin: sweepBegin,
                  end: sweepEnd,
                  colors: [
                    tierColor.withValues(alpha: 0.24),
                    Colors.white.withValues(alpha: 0.82),
                    glowColor.withValues(alpha: 0.68),
                    tierColor.withValues(alpha: 0.22),
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: glowColor.withValues(alpha: 0.34),
                    blurRadius: 28,
                    spreadRadius: 1,
                    offset: const Offset(0, 8),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: child,
            );
          },
          child: GlassSurface(
            borderRadius: 22.6,
            forceBlur: true,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22.6),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    glowColor.withValues(alpha: 0.18),
                    tierColor.withValues(alpha: 0.07),
                    Colors.black.withValues(alpha: 0.22),
                  ],
                ),
              ),
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 11, 12, 13),
                    child: Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                tierColor.withValues(alpha: 0.34),
                                glowColor.withValues(alpha: 0.14),
                              ],
                            ),
                            border: Border.all(
                              color: tierColor.withValues(alpha: 0.85),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: glowColor.withValues(alpha: 0.42),
                                blurRadius: 14,
                              ),
                            ],
                          ),
                          child: Icon(
                            badge.icon,
                            size: 22,
                            color: tierColor,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    'BADGE UNLOCKED',
                                    style: TextStyle(
                                      fontFamily: 'Outfit',
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.3,
                                      color: tierColor,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: tierColor.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: tierColor.withValues(alpha: 0.48),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Text(
                                      badge.tier.label,
                                      style: TextStyle(
                                        fontFamily: 'Outfit',
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.7,
                                        color: tierColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                badge.title,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(
                                  fontFamily: 'Outfit',
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                badge.requirement,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: CadenzaColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: widget.onDismiss,
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.close_rounded,
                              size: 14,
                              color: Colors.white.withValues(alpha: 0.8),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 18,
                    right: 18,
                    bottom: 0,
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey('badge-bar-${widget.toast.id}'),
                      tween: Tween(begin: 1.0, end: 0.0),
                      duration: widget.toast.duration,
                      builder: (_, v, _) => ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: v,
                          minHeight: 2.4,
                          backgroundColor: Colors.transparent,
                          valueColor: AlwaysStoppedAnimation<Color>(tierColor),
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
