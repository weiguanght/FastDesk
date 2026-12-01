import 'package:flutter/foundation.dart';
import 'package:xterm/xterm.dart';

import '../models/model.dart';
import '../models/terminal_model.dart';
import '../models/input_modifier_utils.dart';
import 'terminal_keyboard.dart';

enum MobileTerminalStatus { connecting, ready, reconnecting, closed, error }

class MobileTerminalModel extends TerminalModel {
  MobileTerminalModel(FFI parent, int terminalId) : super(parent, terminalId) {
    final send = terminal.onOutput;
    terminal.onOutput = (data) {
      if (status != MobileTerminalStatus.closed) send?.call(data);
    };
  }

  ValueChanged<List<int>>? onPersistentSessions;
  MobileTerminalStatus status = MobileTerminalStatus.connecting;
  String statusMessage = '';
  int? exitCode;
  DateTime? attachedLocallyAt;

  @override
  void onReady() {
    if (status == MobileTerminalStatus.closed) return;
    super.onReady();
  }

  @override
  Future<void> openTerminal({bool force = false}) async {
    if (terminalOpened && !force) return;
    status = terminalOpened
        ? MobileTerminalStatus.reconnecting
        : MobileTerminalStatus.connecting;
    statusMessage = '';
    notifyListeners();
    await super.openTerminal(force: force);
  }

  Future<void> submitCommand(String text) async {
    if (status != MobileTerminalStatus.ready || text.trim().isEmpty) return;
    await pasteText(text);
    if (status == MobileTerminalStatus.ready) await sendVirtualKey('\r');
  }

  void sendShortcut(String label) {
    if (status != MobileTerminalStatus.ready) return;
    final key = _shortcutKeys[label];
    if (key != null) {
      terminal.keyInput(key);
    } else {
      sendVirtualKey(const {
            'Ctrl+C': '\x03',
            'Ctrl+D': '\x04',
            'Ctrl+Z': '\x1a'
          }[label] ??
          label);
    }
  }

  void sendKeyboardKey(MobileTerminalKeyInput input) {
    if (status != MobileTerminalStatus.ready) return;
    final cursor = const {'↑': 'A', '↓': 'B', '→': 'C', '←': 'D'}[input.key];
    if (cursor != null &&
        !input.ctrl &&
        !input.alt &&
        !input.shift &&
        !input.meta) {
      // xterm 4.0 binds AppCuKeys to keypad mode; use the actual cursor mode.
      sendVirtualKey('\x1b${terminal.cursorKeysMode ? 'O' : '['}$cursor');
      return;
    }
    final key = _shortcutKeys[input.key];
    if (key != null) {
      terminal.keyInput(key,
          ctrl: input.ctrl, alt: input.alt || input.meta, shift: input.shift);
    } else {
      sendVirtualKey(applyTerminalInputModifiers(input.key,
          ctrlLocked: input.ctrl, altLocked: input.alt || input.meta));
    }
  }

  static const _shortcutKeys = {
    'Esc': TerminalKey.escape,
    'Backspace': TerminalKey.backspace,
    'Tab': TerminalKey.tab,
    'Enter': TerminalKey.enter,
    '↑': TerminalKey.arrowUp,
    '↓': TerminalKey.arrowDown,
    '←': TerminalKey.arrowLeft,
    '→': TerminalKey.arrowRight,
    'Home': TerminalKey.home,
    'End': TerminalKey.end,
    'PgUp': TerminalKey.pageUp,
    'PgDn': TerminalKey.pageDown,
    'Ins': TerminalKey.insert,
    'Del': TerminalKey.delete,
    'F1': TerminalKey.f1,
    'F2': TerminalKey.f2,
    'F3': TerminalKey.f3,
    'F4': TerminalKey.f4,
    'F5': TerminalKey.f5,
    'F6': TerminalKey.f6,
    'F7': TerminalKey.f7,
    'F8': TerminalKey.f8,
    'F9': TerminalKey.f9,
    'F10': TerminalKey.f10,
    'F11': TerminalKey.f11,
    'F12': TerminalKey.f12,
  };

  @override
  void handleTerminalResponse(Map<String, dynamic> evt) {
    if (TerminalModel.getTerminalIdFromEvt(evt) != terminalId) return;
    switch (evt['type']) {
      case 'opened':
        status = TerminalModel.getSuccessFromEvt(evt)
            ? MobileTerminalStatus.ready
            : MobileTerminalStatus.error;
        statusMessage = evt['message']?.toString() ?? '';
        exitCode = null;
        if (status == MobileTerminalStatus.ready) {
          attachedLocallyAt ??= DateTime.now();
        }
        break;
      case 'error':
        status = MobileTerminalStatus.error;
        statusMessage = evt['message']?.toString() ?? '';
        break;
      case 'closed':
        status = MobileTerminalStatus.closed;
        exitCode = TerminalModel.getExitCodeFromEvt(evt);
        break;
    }
    super.handleTerminalResponse(evt);
    if (evt['type'] != 'data') notifyListeners();
    if (evt['type'] != 'opened' ||
        TerminalModel.getTerminalIdFromEvt(evt) != terminalId ||
        !TerminalModel.getSuccessFromEvt(evt)) return;
    onPersistentSessions?.call(
      (evt['persistent_sessions'] as List<dynamic>? ?? [])
          .whereType<int>()
          .where((id) => id >= 0)
          .toSet()
          .toList(),
    );
  }

  @override
  void dispose() {
    onPersistentSessions = null;
    super.dispose();
  }
}
