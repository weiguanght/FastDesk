import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/models/android_render_texture.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('rustdesk/android_texture');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('native texture keeps 4K dimensions and releases on session close',
      () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add('${call.method}:${call.arguments['key']}');
      return call.method == 'create' ? 42 : null;
    });
    final texture = AndroidRenderTexture('session', 0);
    await texture.ready;
    expect(texture.id, 42);
    expect(texture.update(3840, 2160), isTrue);
    expect([texture.width, texture.height], [3840, 2160]);
    expect(texture.update(3840, 2160), isFalse);
    expect(texture.update(2160, 3840), isTrue);
    await texture.dispose();
    expect(texture.active, isFalse);
    expect(texture.id, isNull);
    expect(calls, ['create:session:0', 'close:session:0']);
  });

  test('closing during native creation does not leak or revive a texture',
      () async {
    final created = Completer<int>();
    var closes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'create') return created.future;
      closes++;
      return null;
    });
    final texture = AndroidRenderTexture('session', 0);
    final closing = texture.dispose();
    created.complete(43);
    await closing;
    expect(texture.update(3840, 2160), isFalse);
    expect(texture.id, isNull);
    expect(closes, 1);
  });
}
