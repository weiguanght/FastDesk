import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/platform_model.dart';

Future<void> startPairedIpv6Discovery() async {
  const channel = MethodChannel('rustdesk/paired_ipv6');
  channel.setMethodCallHandler((call) async {
    if (call.method == 'devices') {
      await bind.mainSetLocalOption(
          key: 'paired-ipv6-discovery', value: jsonEncode(call.arguments));
      bind.mainLoadLanPeers();
    } else if (call.method == 'error') {
      debugPrint('${call.arguments}');
    }
  });
  try {
    await channel.invokeMethod<void>('start');
  } on PlatformException catch (error) {
    debugPrint('RustDesk paired device discovery: $error');
  }
}
