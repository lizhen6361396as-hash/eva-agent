// Opening files an external agent (Antigravity, Claude, Codex) made.
// On this phone the agent host runs in the phone's Linux environment, so the
// file is already local: resolve its guest path and hand it to the app that
// opens its type. A remote Host's file is not reachable from here yet.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/artifact_files.dart' show artifactErrorText;
import '../../../state/artifacts.dart' show baseName, filesChannelProvider, mimeTypeOf;
import '../../../state/connection_state.dart' show activeConnectionProvider;

Future<void> openAgentFile(BuildContext context, WidgetRef ref, String path) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final conn = ref.read(activeConnectionProvider).value;
  if (conn == null) {
    messenger?.showSnackBar(SnackBar(content: Text(appL10n.commonEngineUnreachable)));
    return;
  }
  if (!conn.isLocal) {
    messenger?.showSnackBar(const SnackBar(content: Text('远程主机的文件暂不支持直接打开')));
    return;
  }
  try {
    final channel = ref.read(filesChannelProvider);
    final host = await channel.resolveGuest(path);
    if (host == null) {
      messenger?.showSnackBar(SnackBar(content: Text('未找到文件：$path')));
      return;
    }
    await channel.open(host, name: baseName(path), mime: mimeTypeOf(path));
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(artifactErrorText(e))));
  }
}
