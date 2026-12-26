import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../common/status_chip.dart' show AnimatedStatusDot;
import '../remote/host_status.dart';
import '../remote/host_switcher.dart';
import '../remote/remote_screen.dart';
import 'eva_theme.dart';

/// EVA 的 DSH Remote 主机入口胶囊：显示当前主机与连接态（`● 本机 ⌄` / `● <主机名> ⌄`），
/// 点一下直接打开「切换主机」面板（[showHostSheet]），不用再走 04 插入栓 → 全部功能 → DSH Remote。
/// 用在 01 終端對話顶栏与指挥抽屉。
class EvaRemoteChip extends ConsumerWidget {
  const EvaRemoteChip({super.key, required this.tokens, this.maxWidth = 132});

  final EvaThemeTokens tokens;
  final double maxWidth;

  Future<void> _openSwitcher(BuildContext context) {
    final navigator = Navigator.of(context, rootNavigator: true);
    return showHostSheet(
      context,
      onManage: () => unawaited(
        navigator.push(MaterialPageRoute<void>(builder: (_) => const RemoteScreen())),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final host = ref.watch(activeHostProvider);
    final name = ref.watch(hostNameProvider(host)) ?? (host.isLocal ? l10n.commonThisPhone : l10n.commonRemoteHost);
    final status = watchHostStatus(ref, host);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Tooltip(
        message: l10n.remoteSwitchHost,
        child: Semantics(
          button: true,
          label: '${l10n.remoteSwitchHost} · $name · ${status.label}',
          child: ExcludeSemantics(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(_openSwitcher(context)),
              child: Container(
                padding: const EdgeInsets.fromLTRB(9, 5, 5, 5),
                decoration: BoxDecoration(
                  color: tokens.glassFill,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: host.isLocal ? tokens.hairline : tokens.accentPrimary.withValues(alpha: 0.45),
                    width: 0.85,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedStatusDot(tone: status.tone, size: 6.5),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                      ),
                    ),
                    const SizedBox(width: 1),
                    Icon(Icons.expand_more_rounded, size: 15, color: tokens.textSecondary),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
