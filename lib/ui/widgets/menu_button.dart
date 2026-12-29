import 'package:material_ui/material_ui.dart';

/// ホーム・牌譜メニュー・読みクイズの難易度に並べる大きなボタン(アイコン+見出し+
/// 説明文)。アイコンを省くと、その分の高さを使って説明文を折り返す。
///
/// 大きさは固定。端末の文字サイズを大きくしていて中身が収まらないときは、
/// あふれさせずに中身ごと縮小する。
class MenuButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String subtitle;
  final VoidCallback? onTap;
  final double width;

  const MenuButton({
    super.key,
    this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
    this.width = 200,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return SizedBox(
      width: width,
      height: 92,
      child: FilledButton.tonal(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF1B4D2B),
          disabledBackgroundColor: const Color(0xFF163020),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFF2E7D32)),
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 26,
                  color: enabled
                      ? const Color(0xFFFFE082)
                      : const Color(0x66FFE082),
                ),
                const SizedBox(height: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  color: enabled ? Colors.white : Colors.white38,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: icon == null ? width - 24 : double.infinity,
                ),
                child: Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54, fontSize: 10.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
