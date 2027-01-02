import 'package:flutter/foundation.dart';

/// 图片链路诊断日志总开关。
///
/// 定位「全站网络封面 / 账户头像全部停在占位图」时把它改成 true，
/// 再用 `hilog -x | grep 'MELUNE v3'` 抓 img resolve/hit/ok/paint 分段埋点。
/// 平时必须是 false：每张封面都刷一条日志会污染 hilog、拖慢首屏。
const bool kMeluneImageDebugLog = false;

void meluneImageLog(String message) {
  if (kMeluneImageDebugLog) debugPrint(message);
}