import 'package:flutter/material.dart';

/// 手機底部安全距離：系統手勢列／工具列佔的高度。
///
/// 有些手機底部工具列會蓋住 App 最下面的按鈕與操作區，
/// 所有貼底的控制（導覽列、地圖小卡、表單/清單底部按鈕、
/// 彈窗）都要再加上這段距離，操作範圍才不會被擋。
double bottomSafeInset(BuildContext context) =>
    MediaQuery.viewPaddingOf(context).bottom;

/// 捲動清單的底部留白：基本留白＋底部安全距離（＋額外空間如 FAB）。
EdgeInsets scrollBottomPadding(
  BuildContext context, {
  double base = 16,
  double extra = 0,
}) {
  return EdgeInsets.fromLTRB(
    16,
    16,
    16,
    base + extra + bottomSafeInset(context),
  );
}

/// 貼底浮層（地圖小卡、提示卡）距離畫面底部的距離。
double bottomOverlayOffset(BuildContext context, {double base = 12}) =>
    base + bottomSafeInset(context);
