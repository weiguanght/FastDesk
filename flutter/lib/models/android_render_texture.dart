import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

class AndroidRenderTexture {
  static const _channel = MethodChannel('rustdesk/android_texture');
  final String key;
  final int display;
  int? id;
  int width = 0;
  int height = 0;
  bool active = false;
  bool _disposed = false;
  late final Future<void> _creating;
  Future<void> get ready => _creating;

  AndroidRenderTexture(String sessionId, this.display)
      : key = '$sessionId:$display' {
    _creating = _create();
  }

  Future<void> _create() async {
    try {
      id = await _channel.invokeMethod<int>('create', {'key': key});
    } catch (error) {
      debugPrint('Android texture creation failed: $error');
    }
  }

  bool update(int w, int h) {
    if (_disposed || id == null || w <= 0 || h <= 0) return false;
    final changed = !active || width != w || height != h;
    width = w;
    height = h;
    active = true;
    return changed;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    active = false;
    await _creating;
    if (id != null) {
      try {
        await _channel.invokeMethod<void>('close', {'key': key});
      } catch (error) {
        debugPrint('Android texture close failed: $error');
      }
    }
    id = null;
  }
}
