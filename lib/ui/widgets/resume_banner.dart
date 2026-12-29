import 'package:material_ui/material_ui.dart';

import '../../session/suspend.dart';
import '../../session/suspend_store.dart';

/// 「中断した対局がある」の帯(復帰/破棄ボタン付き)。保存が無ければ何も出さない。
/// 部屋を作るロビー(ネット対戦・ソロ共用)と、通信対戦の無いビルドのホーム画面の両方で使う。
/// ホーム画面は対局中も残っているので、保存・破棄のたびに読み直す
/// (読み直さないと、復帰した後や次の中断の後に古い対局を出してしまう)。
class ResumeBanner extends StatefulWidget {
  final void Function(SuspendedHostGame saved) onResume;

  const ResumeBanner({super.key, required this.onResume});

  @override
  State<ResumeBanner> createState() => _ResumeBannerState();
}

class _ResumeBannerState extends State<ResumeBanner> {
  SuspendedHostGame? _saved;

  @override
  void initState() {
    super.initState();
    SuspendStore.hostRevision.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    SuspendStore.hostRevision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final saved = await SuspendStore.loadHost();
    if (mounted) setState(() => _saved = saved);
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved;
    if (saved == null) return const SizedBox.shrink();
    return SuspendedGameCard(
      title: '中断した対局: ${saved.roomName}',
      subtitle:
          '${saved.savedAt.month}/${saved.savedAt.day} '
          '${saved.savedAt.hour}:${saved.savedAt.minute.toString().padLeft(2, '0')} 中断'
          '${saved.guestNames.isEmpty ? '' : ' / 合流待ち: ${saved.guestNames.join('、')}'}',
      onResume: () => widget.onResume(saved),
      onDiscard: SuspendStore.clearHost,
    );
  }
}

/// 中断した対局のカードの見た目(ホストの帯と、参加者の復帰カードで共用)。
/// 幅が狭いときはボタンを文字の下に置く(横に並べると文字が 1 字ずつ折り返す)。
class SuspendedGameCard extends StatelessWidget {
  /// 先頭の印(null なら中断のアイコン)
  final Widget? leading;
  final String title;
  final String subtitle;
  final VoidCallback? onResume;
  final bool showResume;
  final VoidCallback onDiscard;

  const SuspendedGameCard({
    super.key,
    this.leading,
    required this.title,
    required this.subtitle,
    required this.onResume,
    this.showResume = true,
    required this.onDiscard,
  });

  /// これより狭ければボタンを下に置く
  static const double _sideBySideMinWidth = 360;

  @override
  Widget build(BuildContext context) {
    final actions = Wrap(
      spacing: 4,
      children: [
        if (showResume)
          FilledButton(onPressed: onResume, child: const Text('復帰する')),
        IconButton(
          tooltip: '復帰情報を破棄',
          icon: const Icon(Icons.delete_outline, color: Colors.white38),
          onPressed: onDiscard,
        ),
      ],
    );
    return Card(
      color: const Color(0xFF4E3D13),
      margin: const EdgeInsets.only(bottom: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= _sideBySideMinWidth;
          final tile = ListTile(
            dense: true,
            leading:
                leading ??
                const Icon(
                  Icons.pause_circle_outline,
                  color: Color(0xFFFFE082),
                ),
            title: Text(title),
            subtitle: Text(
              subtitle,
              style: const TextStyle(fontSize: 11, color: Colors.white54),
            ),
            trailing: wide ? actions : null,
          );
          if (wide) return tile;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              tile,
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: actions,
              ),
            ],
          );
        },
      ),
    );
  }
}
