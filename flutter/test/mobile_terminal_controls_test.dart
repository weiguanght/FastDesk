import 'package:flutter/material.dart';
import 'package:flutter_hbb/mobile/mobile_terminal_model.dart';
import 'package:flutter_hbb/mobile/terminal_input_bar.dart';
import 'package:flutter_hbb/mobile/terminal_keyboard.dart';
import 'package:flutter_hbb/mobile/terminal_session_page.dart';
import 'package:flutter_hbb/mobile/terminal_toolbar.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/terminal_mouse_handler.dart';
import 'package:xterm/xterm.dart';
import 'package:flutter_hbb/models/terminal_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeFFI implements FFI {
  @override
  String id = 'test-peer';
  @override
  final Map<int, TerminalModel> terminalModels = {};
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CapturingTerminal extends MobileTerminalModel {
  _CapturingTerminal(super.parent, super.terminalId) {
    terminal.onOutput = sent.add;
  }
  final sent = <String>[];
  @override
  Future<void> sendVirtualKey(String data) async => sent.add(data);
}

void main() {
  testWidgets(
      '44pt toolbar keeps tabs and session navigation separate from kill',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final actions = <String>[];
    int? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      MobileTerminalToolbar(
          title: 'Build server',
          label: (text) => text,
          onSessions: () => actions.add('sessions'),
          onDesktop: () => actions.add('desktop'),
          onCloseTab: () => actions.add('terminate'),
          onBack: () => actions.add('sessions')),
      MobileTerminalTabs(
          terminalIds: const [0, 2],
          selectedId: 0,
          title: (id) => '#${id + 1}',
          onSelect: (id) => selected = id),
    ]))));
    expect(tester.getSize(find.byType(MobileTerminalToolbar)).height, 44);
    await tester.tap(find.text('#3'));
    expect(selected, 2);
    await tester.tap(find.byTooltip('Terminal sessions'));
    await tester.tap(find.text('Build server'));
    await tester.tap(find.byTooltip('Remote desktop'));
    expect(actions, ['sessions', 'sessions', 'desktop']);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terminate session'));
    await tester.pumpAndSettle();
    expect(actions.last, 'terminate');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'capsule supports clipboard, keyboard switching and command drafts',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    final actions = <String>[];
    final keys = <String>[];
    Widget controls(
            {bool editing = false, bool canCopy = true, bool ready = true}) =>
        MaterialApp(
            home: Scaffold(
                body: Align(
          alignment: Alignment.bottomCenter,
          child: MobileTerminalInputBar(
            canCopy: canCopy,
            canInput: ready,
            keyboardVisible: true,
            customKeyboard: true,
            editingCommand: editing,
            showExtraKeys: true,
            ctrlLocked: true,
            altLocked: false,
            commandController: controller,
            commandFocusNode: focus,
            label: (text) => text,
            onCopy: () => actions.add('copy'),
            onPaste: () => actions.add('paste'),
            onSelectAll: () => actions.add('select-all'),
            onKeyboard: () => actions.add('hide-keyboard'),
            onSwitchKeyboard: () => actions.add('system-keyboard'),
            onCommand: () => actions.add('editor'),
            onSend: () => actions.add(controller.text),
            onExtraKeys: () => actions.add('keys'),
            onKey: keys.add,
          ),
        )));
    await tester.pumpWidget(controls(canCopy: false));
    await tester.tap(find.byTooltip('Clipboard and terminal tools'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<PopupMenuItem<String>>(find.ancestor(
                of: find.text('Copy to clipboard'),
                matching: find.byType(PopupMenuItem<String>)))
            .enabled,
        isFalse);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.pumpWidget(controls());
    for (final text in [
      'Copy to clipboard',
      'Paste',
      'Select All',
      'Show terminal extra keys'
    ]) {
      await tester.tap(find.byTooltip('Clipboard and terminal tools'));
      await tester.pumpAndSettle();
      await tester.tap(text == 'Show terminal extra keys'
          ? find.byType(CheckedPopupMenuItem<String>)
          : find.text(text));
      await tester.pumpAndSettle();
    }
    for (final tooltip in [
      'Hide keyboard',
      'Use system keyboard',
      'Edit command'
    ]) {
      await tester.tap(find.byTooltip(tooltip));
    }
    expect(actions, [
      'copy',
      'paste',
      'select-all',
      'keys',
      'hide-keyboard',
      'system-keyboard',
      'editor'
    ]);
    await tester.tap(find.text('↑'));
    expect(keys, ['↑']);
    await tester.pumpWidget(controls(editing: true));
    await tester.enterText(find.byType(TextField), 'echo hello');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    expect(actions.last, 'echo hello');
    await tester.pumpWidget(controls(editing: true, ready: false));
    expect(
        tester
            .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.send_outlined))
            .onPressed,
        isNull);
    expect(controller.text, 'echo hello');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'two-page keyboard has one-shot and latched modifiers and repeat stops on release',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final keys = <MobileTerminalKeyInput>[];
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pump();
    }

    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      backgroundColor: Colors.black,
      body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 238,
            child: MobileTerminalKeyboard(
                enabled: true, label: (text) => text, onInput: keys.add),
          )),
    )));
    await tap('Shift');
    await tap('1');
    expect(keys.last.key, '!');
    await tap('A');
    expect(keys.last.key, 'a');
    expect(keys.last.shift, isFalse);
    await tap('Ctrl');
    await tap('C');
    expect(keys.last.ctrl, isTrue);
    await tap('C');
    expect(keys.last.ctrl, isFalse);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tap('Ctrl');
    await tap('C');
    await tap('D');
    expect(keys.last.ctrl, isTrue);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.drag(find.byType(PageView), const Offset(-280, 0));
    await tester.pumpAndSettle();
    await tap('F12');
    expect(keys.last.key, 'F12');
    final count = keys.length;
    await tap('PrtScr');
    expect(keys.length, count);
    final gesture = await tester.startGesture(tester.getCenter(find.text('◀')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 240));
    expect(keys.length, greaterThan(count + 1));
    await gesture.up();
    final released = keys.length;
    await tester.pump(const Duration(milliseconds: 300));
    expect(keys.length, released);
    await tap('Caps');
    await tester.drag(find.byType(PageView), const Offset(280, 0));
    await tester.pumpAndSettle();
    await tap('A');
    expect(keys.last.key, 'A');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'session cards target their own shell; choosing and creating return an ID',
      (tester) async {
    final models = [
      MobileTerminalModel(_FakeFFI(), 0),
      MobileTerminalModel(_FakeFFI(), 2)
    ];
    for (final model in models) {
      addTearDown(model.dispose);
    }
    final actions = <String>[];
    final names = {0: 'session1', 2: 'session3'};
    int? result;
    var keep = true;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                      child: const Text('Open'),
                      onPressed: () async {
                        result = await Navigator.push<int>(
                            context,
                            MaterialPageRoute(
                                builder: (_) => MobileTerminalSessionPage(
                                      deviceName: 'Build server',
                                      models: () => models,
                                      title: (id) => names[id]!,
                                      subtitle: (_) => 'Ready',
                                      label: (text) => text,
                                      onRename: (id) async {
                                        actions.add('rename:$id');
                                        names[id] = 'Renamed';
                                      },
                                      onTerminate: (id) async {
                                        actions.add('terminate:$id');
                                      },
                                      keepSessions: () => keep,
                                      onKeepSessions: () async {
                                        keep = !keep;
                                      },
                                      onExitConnection: () =>
                                          actions.add('leave'),
                                    )));
                      }),
                ))));
    Future<void> open() async {
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.byTooltip('Session actions').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(actions, ['rename:2']);
    expect(find.text('Renamed'), findsOneWidget);
    await tester.tap(find.byTooltip('Session actions').first);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(actions, ['rename:2']);
    await tester.tap(find.byTooltip('Session actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terminate session'));
    await tester.pumpAndSettle();
    expect(actions.last, 'terminate:0');
    await tester.tap(find.text('Renamed'));
    await tester.pumpAndSettle();
    expect(result, 2);
    await open();
    await tester.tap(find.text('Create session'));
    await tester.pumpAndSettle();
    expect(result, -1);
    await open();
    Navigator.of(tester.element(find.byType(MobileTerminalSessionPage))).pop();
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(actions, ['rename:2', 'terminate:0']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyboard mode transition attaches IME', (tester) async {
    final focus = FocusNode();
    final controller = TerminalController();
    final terminal = Terminal();
    addTearDown(focus.dispose);
    addTearDown(controller.dispose);
    Widget view(bool hardwareOnly) => MaterialApp(
        home: TerminalMouseInteraction(terminal,
            controller: controller,
            focusNode: focus,
            autofocus: true,
            hardwareKeyboardOnly: hardwareOnly,
            theme: TerminalThemes.whiteOnBlack));
    await tester.pumpWidget(view(true));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isFalse);
    focus.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => focus.requestFocus());
    await tester.pumpWidget(view(false));
    await tester.pump();
    expect(tester.testTextInput.hasAnyClients, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.pumpWidget(view(true));
    await tester.pump();
    expect(tester.testTextInput.hasAnyClients, isFalse);
    focus.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => focus.requestFocus());
    await tester.pumpWidget(view(false));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
  });

  test(
      'custom terminal keys preserve control bytes and application cursor sequences',
      () {
    final model = _CapturingTerminal(_FakeFFI(), 0);
    addTearDown(model.dispose);
    model.status = MobileTerminalStatus.ready;
    model.sendKeyboardKey(const MobileTerminalKeyInput('c', ctrl: true));
    model.sendKeyboardKey(const MobileTerminalKeyInput('x', meta: true));
    model.sendKeyboardKey(const MobileTerminalKeyInput('Enter'));
    model.sendKeyboardKey(const MobileTerminalKeyInput('F12'));
    model.terminal.write('\x1b[?1h');
    model.sendKeyboardKey(const MobileTerminalKeyInput('↑'));
    expect(model.sent, ['\x03', '\x1bx', '\r', '\x1b[24~', '\x1bOA']);
    model.sent.clear();
    model.status = MobileTerminalStatus.closed;
    model.sendKeyboardKey(const MobileTerminalKeyInput('c', ctrl: true));
    model.sendShortcut('Ctrl+D');
    expect(model.sent, isEmpty);
  });

  test('mobile reconnect restores retained sessions and reports shell exit',
      () async {
    final ffi = _FakeFFI();
    final model = MobileTerminalModel(ffi, 0);
    ffi.terminalModels[0] = model;
    addTearDown(model.dispose);
    final restored = <List<int>>[];
    model.onPersistentSessions = restored.add;
    expect(model.status, MobileTerminalStatus.connecting);
    model.handleTerminalResponse({
      'type': 'opened',
      'terminal_id': 2,
      'success': true,
      'persistent_sessions': [0, 2],
    });
    expect(restored, isEmpty);
    model.handleTerminalResponse({
      'type': 'opened',
      'terminal_id': 0,
      'success': false,
      'message': 'Permission denied',
    });
    expect(model.status, MobileTerminalStatus.error);
    expect(model.statusMessage, 'Permission denied');
    model.handleTerminalResponse({
      'type': 'opened',
      'terminal_id': 0,
      'success': true,
      'persistent_sessions': [0, 2, 2, -1],
    });
    await Future<void>.delayed(Duration.zero);
    expect(restored, [
      [0, 2]
    ]);
    expect(model.status, MobileTerminalStatus.ready);
    final attached = model.attachedLocallyAt;
    expect(attached, isNotNull);
    model.handleTerminalResponse(
        {'type': 'opened', 'terminal_id': 0, 'success': true});
    expect(model.attachedLocallyAt, attached);
    final output = <String>[];
    model.terminal.onOutput = output.add;
    model.sendShortcut('↑');
    model.sendShortcut('F12');
    expect(output, ['\x1b[A', '\x1b[24~']);
    model.handleTerminalResponse({
      'type': 'closed',
      'terminal_id': 0,
      'exit_code': 7,
    });
    expect(model.status, MobileTerminalStatus.closed);
    expect(model.exitCode, 7);
    expect(model.terminalOpened, isFalse);
    model.onReady();
    expect(model.status, MobileTerminalStatus.closed);
  });
}
