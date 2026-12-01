import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/models/input_modifier_utils.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/terminal_copy_shortcut.dart';
import 'package:flutter_hbb/models/terminal_model.dart';
import 'package:flutter_hbb/models/terminal_mouse_handler.dart';
import 'package:flutter_hbb/mobile/terminal_keyboard_utils.dart';
import 'package:flutter_hbb/mobile/mobile_terminal_model.dart';
import 'package:flutter_hbb/mobile/terminal_toolbar.dart';
import 'package:flutter_hbb/mobile/terminal_input_bar.dart';
import 'package:flutter_hbb/mobile/terminal_keyboard.dart';
import 'package:flutter_hbb/mobile/terminal_session_page.dart';
import 'package:flutter_hbb/mobile/terminal_strings.dart';
import 'package:flutter_hbb/web/dummy.dart'
    if (dart.library.html) 'package:flutter_hbb/web/terminal_font.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:xterm/xterm.dart';
import '../../desktop/pages/terminal_connection_manager.dart';
import '../../consts.dart';

const _terminalBackgroundOpacity = 0.7;

Widget _buildTerminalViewForPlatform({
  required bool reportMouseInput,
  required bool reportTouchInput,
  required Terminal terminal,
  required TerminalController controller,
  required FocusNode focusNode,
  required TerminalStyle textStyle,
  required EdgeInsets padding,
  required bool deleteDetection,
  required Map<ShortcutActivator, Intent>? shortcuts,
  required FocusOnKeyEventCallback onKeyEvent,
  required void Function(TapDownDetails, CellOffset) onSecondaryTapDown,
  double backgroundOpacity = _terminalBackgroundOpacity,
  bool autofocus = true,
  TerminalTheme theme = TerminalThemes.defaultTheme,
  bool hardwareKeyboardOnly = false,
}) {
  if (reportMouseInput || reportTouchInput) {
    return TerminalMouseInteraction(
      terminal,
      key: ObjectKey(terminal),
      controller: controller,
      theme: theme,
      hardwareKeyboardOnly: hardwareKeyboardOnly,
      focusNode: focusNode,
      autofocus: autofocus,
      textStyle: textStyle,
      deleteDetection: deleteDetection,
      reportTouchInput: reportTouchInput,
      shortcuts: shortcuts,
      onKeyEvent: onKeyEvent,
      backgroundOpacity: backgroundOpacity,
      padding: padding,
      onSecondaryTapDown: onSecondaryTapDown,
    );
  }
  return TerminalView(
    terminal,
    key: ObjectKey(terminal),
    controller: controller,
    theme: theme,
    hardwareKeyboardOnly: hardwareKeyboardOnly,
    focusNode: focusNode,
    autofocus: autofocus,
    textStyle: textStyle,
    deleteDetection: deleteDetection,
    shortcuts: shortcuts,
    onKeyEvent: onKeyEvent,
    backgroundOpacity: backgroundOpacity,
    padding: padding,
    onSecondaryTapDown: onSecondaryTapDown,
  );
}

class TerminalPage extends StatefulWidget {
  const TerminalPage({
    Key? key,
    required this.id,
    required this.password,
    required this.isSharedPassword,
    this.forceRelay,
    this.connToken,
  }) : super(key: key);
  final String id;
  final String? password;
  final bool? forceRelay;
  final bool? isSharedPassword;
  final String? connToken;
  final terminalId = 0;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  bool get _canConfigureTerminalClipboardPermission =>
      canConfigureTerminalClipboardPermission(
        settingsDisabled: bind.isDisableSettings(),
        optionFixed: isOptionFixed(kOptionAllowTerminalClipboardWrite),
      );
  bool get _canHandleTerminalClipboardWriteRequest =>
      canHandleTerminalClipboardWriteRequest(
        localOption: bind.mainGetLocalOption(
          key: kOptionAllowTerminalClipboardWrite,
        ),
        canConfigurePermission: _canConfigureTerminalClipboardPermission,
      );

  late FFI _ffi;
  final Map<int, TerminalModel> _terminalTabs = {};
  int _selectedTerminalId = 0;
  late int _initialTerminalId;
  TerminalModel get _terminalModel => _terminalTabs[_selectedTerminalId]!;
  final _terminalFocusNode = FocusNode();
  final _commandFocusNode = FocusNode();
  final Map<int, TextEditingController> _commandControllers = {};
  final Map<int, String> _terminalNames = {};
  bool _editingCommand = false;
  MobileTerminalKeyboardMode _mobileKeyboardMode = MobileTerminalKeyboardMode.compact;
  static const _keepSessionsOption = 'mobile-terminal-keep-sessions';
  static const _selectedTerminalOption = 'mobile-terminal-selected-tab';
  static const _terminalNamesOption = 'mobile-terminal-tab-names';
  late bool _keepTerminalSessions;
  double? _cellHeight;
  double _sysKeyboardHeight = 0;
  Timer? _keyboardDebounce;
  final GlobalKey _keyboardKey = GlobalKey();
  double _keyboardHeight = 0;
  late bool _showTerminalExtraKeys;
  // Ctrl lock state for virtual keyboard: active key presses are mapped to control codes
  bool _ctrlLocked = false;
  bool _altLocked = false;
  // Row3 expand/collapse state for compact keyboard layout
  bool _row3Expanded = false;
  // For iOS edge swipe gesture
  double _swipeStartX = 0;
  double _swipeCurrentX = 0;
  ScaffoldFeatureController<MaterialBanner, MaterialBannerClosedReason>?
      _terminalClipboardNoticeController;
  final _terminalClipboardNotice = TerminalClipboardNoticeCoordinator<int>();

  // For web only.
  // 'monospace' does not work on web, use Google Fonts, `??` is only for null safety.
  final String _robotoMonoFontFamily = isWeb
      ? (GoogleFonts.robotoMono().fontFamily ?? 'monospace')
      : 'monospace';

  SessionID get sessionId => _ffi.sessionId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (isWeb) {
      loadLocalTerminalFontIfNeeded();
    }

    debugPrint(
        '[TerminalPage] Initializing terminal ${widget.terminalId} for peer ${widget.id}');

    // Use shared FFI instance from connection manager
    _ffi = TerminalConnectionManager.getConnection(
      peerId: widget.id,
      password: widget.password,
      isSharedPassword: widget.isSharedPassword,
      forceRelay: widget.forceRelay,
      connToken: widget.connToken,
    );

    _keepTerminalSessions =
        bind.mainGetPeerOptionSync(id: widget.id, key: _keepSessionsOption) != 'N';
    if (!isWebDesktop) _loadTerminalNames();
    final savedTerminalId = isWebDesktop ? null : int.tryParse(
        bind.mainGetPeerOptionSync(id: widget.id, key: _selectedTerminalOption));
    _initialTerminalId = savedTerminalId != null && savedTerminalId >= 0
        ? savedTerminalId : widget.terminalId;
    _selectedTerminalId = _initialTerminalId;
    _createTerminalModel(_initialTerminalId);

    // Web desktop users have full hardware keyboard access, so the on-screen
    // terminal extra keys bar is unnecessary and disabled.
    _showTerminalExtraKeys = !isWebDesktop &&
        mainGetLocalBoolOptionSync(kOptionEnableShowTerminalExtraKeys);
    // Load Row3 expand/collapse state from persistent storage. The raw option
    // read keeps Row3 collapsed when no value has been saved yet.
    _row3Expanded =
        bind.mainGetLocalOption(key: kOptionShowTerminalCtrlKeys) == 'Y';
    // Initialize terminal connection
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ffi.dialogManager
          .showLoading(translate('Connecting...'), onCancel: closeConnection);

      if (_showTerminalExtraKeys) {
        _updateKeyboardHeight();
      }
    });
    _ffi.ffiModel.updateEventListener(_ffi.sessionId, widget.id);
  }

  void _createTerminalModel(int terminalId) {
    final model = isWebDesktop
        ? TerminalModel(_ffi, terminalId)
        : MobileTerminalModel(_ffi, terminalId);
    _terminalTabs[terminalId] = model;
    if (_canHandleTerminalClipboardWriteRequest) {
      model.onClipboardWriteBlocked =
          (text) => _handleTerminalClipboardWriteBlocked(terminalId, text);
      model.onClipboardWriteSucceeded =
          (text) => _handleTerminalClipboardWriteSucceeded(terminalId, text);
    }
    model.onResizeExternal = (w, h, pw, ph) {
      if (terminalId == _selectedTerminalId) _cellHeight = ph * 1.0;
    };
    model.isCtrlLocked = () => _ctrlLocked;
    model.clearCtrlLock = () {
      if (mounted && _ctrlLocked) setState(() => _ctrlLocked = false);
    };
    model.isAltLocked = () => _altLocked;
    model.clearAltLock = () {
      if (mounted && _altLocked) setState(() => _altLocked = false);
    };
    if (isWebDesktop) model.onClosed = () => _removeTerminalTab(terminalId);
    if (model is MobileTerminalModel) {
      model.onPersistentSessions = (ids) {
        if (terminalId == _initialTerminalId) {
          unawaited(_syncTerminalPersistence());
        }
        _restoreTerminalSessions(ids);
      };
    }
    _ffi.registerTerminalModel(terminalId, model);
  }

  Future<void> _syncTerminalPersistence() async {
    if (!mounted || _ffi.closed) return;
    if (bind.sessionGetToggleOptionSync(
          sessionId: sessionId, arg: kOptionTerminalPersistent) !=
        _keepTerminalSessions) {
      await bind.sessionToggleOption(
          sessionId: sessionId, value: kOptionTerminalPersistent);
    }
  }

  void _restoreTerminalSessions(List<int> ids) {
    if (!mounted || _ffi.closed) return;
    final missing = ids.where((id) => !_terminalTabs.containsKey(id)).toList();
    if (missing.isEmpty) return;
    setState(() {
      for (final id in missing) {
        _createTerminalModel(id);
      }
    });
    for (final id in missing) {
      unawaited(_terminalTabs[id]!.openTerminal());
    }
  }

  void _newTerminalTab() {
    final id = _terminalTabs.keys.reduce(max) + 1;
    setState(() {
      _createTerminalModel(id);
      _selectTerminalTab(id);
    });
    unawaited(_terminalTabs[id]!.openTerminal());
  }

  void _selectTerminalTab(int id) {
    _selectedTerminalId = id;
    _cellHeight = null;
    _ctrlLocked = false;
    _altLocked = false;
    unawaited(bind.mainSetPeerOption(
        id: widget.id, key: _selectedTerminalOption, value: id.toString()));
  }

  void _removeTerminalTab(int id) {
    if (!mounted || !_terminalTabs.containsKey(id)) return;
    if (!isWebDesktop) {
      _terminalNames.remove(id);
      unawaited(_saveTerminalNames());
    }
    if (_terminalTabs.length == 1) {
      closeConnection(id: widget.id);
      return;
    }
    _ffi.unregisterTerminalModel(id);
    if (_terminalClipboardNotice.currentForSource(id) != null) {
      _closeTerminalClipboardNotice();
    }
    final model = _terminalTabs.remove(id)!;
    model.dispose();
    _commandControllers.remove(id)?.dispose();
    setState(() {
      if (_selectedTerminalId == id) {
        _selectTerminalTab(_terminalTabs.keys.first);
      }
    });
  }

  Future<void> _closeTerminalTab({int? terminalId}) async {
    final id = terminalId ?? _selectedTerminalId;
    if (!_terminalTabs.containsKey(id)) return;
    final model = _terminalTabs[id]!;
    if (model is MobileTerminalModel &&
        model.status != MobileTerminalStatus.closed) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
              '${mobileTerminalLabel('Terminate session')} — ${_terminalTitle(id)}'),
          content: Text(mobileTerminalLabel(
              'Terminate this shell? Its running commands cannot be restored.')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(translate('Cancel'))),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(mobileTerminalLabel('Terminate session'),
                    style: const TextStyle(color: Colors.redAccent))),
          ],
        ),
      );
      if (confirmed != true ||
          !mounted ||
          _ffi.closed ||
          _terminalTabs[id] != model) return;
    }
    try {
      if (model is! MobileTerminalModel ||
          model.status != MobileTerminalStatus.closed) {
        await bind.sessionCloseTerminal(sessionId: sessionId, terminalId: id);
      }
    } catch (error) {
      debugPrint('[TerminalPage] Failed to terminate terminal: $error');
      if (mounted) showToast(translate('Failed'));
      return;
    }
    if (!mounted || _terminalTabs[id] != model) return;
    _removeTerminalTab(id);
  }

  TextEditingController get _commandController => _commandControllers
      .putIfAbsent(_selectedTerminalId, () => TextEditingController());

  String _terminalTitle(int id) =>
      _terminalNames[id] ?? '${translate('Terminal')} #${id + 1}';

  void _loadTerminalNames() {
    final saved =
        bind.mainGetPeerOptionSync(id: widget.id, key: _terminalNamesOption);
    if (saved.isEmpty) return;
    try {
      final names = jsonDecode(saved) as Map<String, dynamic>;
      for (final entry in names.entries) {
        final id = int.tryParse(entry.key);
        if (id != null && id >= 0 && entry.value is String) {
          _terminalNames[id] = entry.value as String;
        }
      }
    } catch (error) {
      debugPrint('[TerminalPage] Failed to load terminal names: $error');
    }
  }

  Future<void> _saveTerminalNames() => bind.mainSetPeerOption(
      id: widget.id,
      key: _terminalNamesOption,
      value:
          jsonEncode(_terminalNames.map((id, name) => MapEntry('$id', name))));

  Future<void> _renameTerminalTab({int? terminalId}) async {
    final id = terminalId ?? _selectedTerminalId;
    if (!_terminalTabs.containsKey(id)) return;
    final controller = TextEditingController(text: _terminalTitle(id));
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(translate('Rename')),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: InputDecoration(
            labelText: translate('Name'),
            helperText: mobileTerminalLabel(
                'Session names are saved on this device only.'),
            helperMaxLines: 2,
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(translate('Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: Text(translate('OK'))),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || name == null || !_terminalTabs.containsKey(id)) return;
    setState(() {
      if (name.trim().isEmpty) {
        _terminalNames.remove(id);
      } else {
        _terminalNames[id] = name.trim();
      }
    });
    await _saveTerminalNames();
  }

  Future<void> _showTerminalSessions() async {
    _setMobileKeyboard(MobileTerminalKeyboardMode.compact);
    final selected = await Navigator.push<int>(
        context,
        MaterialPageRoute(
          builder: (_) => MobileTerminalSessionPage(
            deviceName: _ffi.ffiModel.pi.hostname.isEmpty
                ? widget.id
                : _ffi.ffiModel.pi.hostname,
            models: () => _terminalTabs.values.cast<MobileTerminalModel>(),
            title: _terminalTitle,
            subtitle: (model) {
              final attached = model.attachedLocallyAt;
              if (attached == null ||
                  model.status != MobileTerminalStatus.ready) {
                return _mobileStatusText(model);
              }
              final time =
                  '${attached.year}-${attached.month.toString().padLeft(2, '0')}-'
                  '${attached.day.toString().padLeft(2, '0')} '
                  '${attached.hour.toString().padLeft(2, '0')}:'
                  '${attached.minute.toString().padLeft(2, '0')}';
              return '${mobileTerminalLabel('Attached locally')} · $time';
            },
            label: mobileTerminalLabel,
            onRename: (id) => _renameTerminalTab(terminalId: id),
            onTerminate: (id) => _closeTerminalTab(terminalId: id),
            keepSessions: () => _keepTerminalSessions,
            onKeepSessions: _toggleKeepTerminalSessions,
            onExitConnection: () => clientClose(sessionId, _ffi),
          ),
        ));
    if (!mounted || _ffi.closed || selected == null) return;
    if (selected == -1) {
      _newTerminalTab();
    } else if (_terminalTabs.containsKey(selected)) {
      setState(() => _selectTerminalTab(selected));
    }
  }

  String _mobileStatusText(MobileTerminalModel model) {
    switch (model.status) {
      case MobileTerminalStatus.ready:
        return translate('Ready');
      case MobileTerminalStatus.connecting:
        return translate('Connecting...');
      case MobileTerminalStatus.reconnecting:
        return mobileTerminalLabel('Reconnecting...');
      case MobileTerminalStatus.closed:
        return '${mobileTerminalLabel('Shell exited')} · ${mobileTerminalLabel('Exit code')}: ${model.exitCode}';
      case MobileTerminalStatus.error:
        return translate('Error');
    }
  }

  void _toggleCommandEditor() {
    setState(() {
      _editingCommand = !_editingCommand;
      _ctrlLocked = false;
      _altLocked = false;
      _mobileKeyboardMode = _editingCommand
          ? MobileTerminalKeyboardMode.system
          : MobileTerminalKeyboardMode.compact;
    });
    if (_editingCommand) {
      _commandFocusNode.requestFocus();
    } else {
      _terminalFocusNode.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }
  }

  void _setMobileKeyboard(MobileTerminalKeyboardMode mode) {
    setState(() {
      _mobileKeyboardMode = mode;
      _ctrlLocked = false;
      _altLocked = false;
      if (mode == MobileTerminalKeyboardMode.custom) _editingCommand = false;
    });
    if (mode != MobileTerminalKeyboardMode.system) {
      _commandFocusNode.unfocus();
      _terminalFocusNode.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    } else {
      (_editingCommand ? _commandFocusNode : _terminalFocusNode).unfocus();
      // xterm attaches its IME listener only after the hardware-only view rebuilds.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _mobileKeyboardMode != MobileTerminalKeyboardMode.system) return;
        (_editingCommand ? _commandFocusNode : _terminalFocusNode)
            .requestFocus();
      });
    }
  }

  void _sendMobileKeyboardKey(MobileTerminalKeyInput input) {
    final key = MobileTerminalKeyInput(input.key,
        ctrl: input.ctrl || _ctrlLocked,
        alt: input.alt || _altLocked,
        shift: input.shift,
        meta: input.meta);
    if (_ctrlLocked || _altLocked) {
      setState(() {
        _ctrlLocked = false;
        _altLocked = false;
      });
    }
    (_terminalModel as MobileTerminalModel).sendKeyboardKey(key);
  }

  Future<void> _submitCommand() async {
    final model = _terminalModel as MobileTerminalModel;
    final controller = _commandController;
    final text = controller.text;
    if (model.status != MobileTerminalStatus.ready || text.trim().isEmpty) {
      return;
    }
    await model.submitCommand(text);
    if (mounted &&
        _terminalTabs[model.terminalId] == model &&
        model.status == MobileTerminalStatus.ready &&
        controller.text == text) controller.clear();
  }

  Future<void> _pasteIntoCommandOrTerminal() async {
    if (!_editingCommand) return _pasteClipboardText();
    final controller = _commandController;
    final model = _terminalModel;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted ||
        _terminalTabs[model.terminalId] != model ||
        data?.text == null) return;
    final selection = controller.selection;
    final start = selection.isValid ? selection.start : controller.text.length;
    final end = selection.isValid ? selection.end : start;
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(start, end, data!.text!),
      selection: TextSelection.collapsed(offset: start + data.text!.length),
    );
  }

  void _toggleMobileExtraKeys() {
    setState(() {
      _showTerminalExtraKeys = !_showTerminalExtraKeys;
      if (!_showTerminalExtraKeys) {
        _ctrlLocked = false;
        _altLocked = false;
      }
    });
    mainSetLocalBoolOption(
        kOptionEnableShowTerminalExtraKeys, _showTerminalExtraKeys);
  }

  void _sendMobileShortcut(String key) {
    if (key == 'Ctrl') {
      setState(() => _ctrlLocked = !_ctrlLocked);
    } else if (key == 'Alt') {
      setState(() => _altLocked = !_altLocked);
    } else {
      (_terminalModel as MobileTerminalModel).sendShortcut(key);
    }
  }

  Future<void> _toggleKeepTerminalSessions() async {
    setState(() => _keepTerminalSessions = !_keepTerminalSessions);
    await bind.mainSetPeerOption(
        id: widget.id, key: _keepSessionsOption,
        value: _keepTerminalSessions ? 'Y' : 'N');
    await _syncTerminalPersistence();
  }

  Future<void> _copyTerminalSelection() async {
    final model = _terminalModel;
    final selection = model.terminalController.selection;
    if (selection == null) return;
    await Clipboard.setData(
        ClipboardData(text: model.terminal.buffer.getText(selection)));
    if (mounted && _terminalTabs[model.terminalId] == model) {
      model.terminalController.clearSelection();
    }
  }

  void _selectAllTerminalText() {
    final model = _terminalModel;
    final buffer = model.terminal.buffer;
    if (buffer.lines.length == 0) return;
    model.terminalController.setSelection(
        buffer.createAnchor(0, 0),
        buffer.createAnchor(model.terminal.viewWidth, buffer.lines.length - 1));
  }

  void _handleTerminalClipboardWriteBlocked(int terminalId, String clipboardText) {
    if (!mounted) return;
    final option = bind.mainGetLocalOption(
      key: kOptionAllowTerminalClipboardWrite,
    );
    final request = _terminalClipboardNotice.recordBlocked(
      source: terminalId,
      text: clipboardText,
      option: option,
      canWrite: (id) => _terminalTabs.containsKey(id) && _canWriteTerminalClipboard,
    );
    if (request != null) _showTerminalClipboardNotice(request);
  }

  void _showTerminalClipboardNotice(
    TerminalClipboardNoticeRequest<int> request,
  ) {
    final controller = ScaffoldMessenger.of(context).showMaterialBanner(
      MaterialBanner(
        leading: const Icon(Icons.content_copy_outlined),
        content: Text(translate(kTerminalClipboardNoticeMessageKey)),
        actions: [
          AnimatedBuilder(
            animation: _terminalClipboardNotice,
            builder: (_, __) => TextButton(
              onPressed: _terminalClipboardNotice.canClaimAction
                  ? _handleTerminalClipboardNegativeAction
                  : null,
              child: Text(translate(request.negativeActionKey)),
            ),
          ),
          AnimatedBuilder(
            animation: _terminalClipboardNotice,
            builder: (_, __) => TextButton(
              onPressed: _terminalClipboardNotice.canClaimAction
                  ? _handleTerminalClipboardPositiveAction
                  : null,
              child: Text(translate(request.actionKey)),
            ),
          ),
        ],
      ),
    );
    _terminalClipboardNoticeController = controller;
    unawaited(controller.closed.then<void>((_) {
      if (identical(_terminalClipboardNoticeController, controller)) {
        _terminalClipboardNoticeController = null;
        _terminalClipboardNotice.noticeClosed();
      }
    }));
  }

  void _handleTerminalClipboardNegativeAction() {
    final request = _terminalClipboardNotice.claimCurrentAction();
    if (request == null) return;
    if (request.persistAllowed) {
      unawaited(_declineTerminalClipboardWrite());
    } else {
      _closeTerminalClipboardNotice();
    }
  }

  void _handleTerminalClipboardPositiveAction() {
    final request = _terminalClipboardNotice.claimCurrentAction();
    if (request == null) return;
    unawaited(_completeTerminalClipboardWrite(request));
  }

  bool get _canWriteTerminalClipboard =>
      _canHandleTerminalClipboardWriteRequest &&
      !_ffi.closed &&
      _ffi.ffiModel.permissions['clipboard'] != false;

  void _handleTerminalClipboardWriteSucceeded(int terminalId, String _) {
    if (_terminalClipboardNotice.currentForSource(terminalId) == null) return;
    _closeTerminalClipboardNotice();
  }

  Future<void> _declineTerminalClipboardWrite() async {
    try {
      await bind.mainSetLocalOption(
        key: kOptionAllowTerminalClipboardWrite,
        value: kTerminalClipboardWriteDenied,
      );
    } catch (error) {
      debugPrint(
          '[TerminalPage] Failed to save terminal clipboard permission: $error');
      return;
    } finally {
      _terminalClipboardNotice.releaseAction();
    }
    _closeTerminalClipboardNotice();
  }

  Future<void> _completeTerminalClipboardWrite(
    TerminalClipboardNoticeRequest<int> request,
  ) async {
    var completed = false;
    try {
      completed = await completeTerminalClipboardWrite(
        clipboardText: request.text,
        canWrite: () => _terminalTabs.containsKey(request.source) &&
            _canWriteTerminalClipboard,
        writeClipboard: writeTerminalClipboard,
        persistAllowed: request.persistAllowed
            ? () => bind.mainSetLocalOption(
                  key: kOptionAllowTerminalClipboardWrite,
                  value: kTerminalClipboardWriteAllowed,
                )
            : null,
      );
    } catch (error) {
      debugPrint(
          '[TerminalPage] Failed to complete terminal clipboard write: $error');
    } finally {
      _terminalClipboardNotice.releaseAction();
    }
    if (!completed) return;
    _closeTerminalClipboardNotice();
  }

  void _closeTerminalClipboardNotice() {
    if (!_terminalClipboardNotice.beginClose()) return;
    final controller = _terminalClipboardNoticeController;
    if (controller == null) {
      debugPrint('[TerminalPage] Clipboard notice controller is missing');
      _terminalClipboardNotice.noticeClosed();
      return;
    }
    controller.close();
  }

  @override
  void dispose() {
    for (final model in _terminalTabs.values) {
      _ffi.unregisterTerminalModel(model.terminalId);
      model.dispose();
    }
    _terminalFocusNode.dispose();
    _commandFocusNode.dispose();
    for (final controller in _commandControllers.values) {
      controller.dispose();
    }
    _keyboardDebounce?.cancel();
    _terminalClipboardNotice.clear();
    _terminalClipboardNoticeController?.close();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
    TerminalConnectionManager.releaseConnection(widget.id);
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();

    _keyboardDebounce?.cancel();
    _keyboardDebounce = Timer(const Duration(milliseconds: 20), () {
      if (!mounted) return;
      final bottomInset = MediaQuery.of(context).viewInsets.bottom;
      setState(() {
        _sysKeyboardHeight = bottomInset;
      });
    });
  }

  void _updateKeyboardHeight() {
    if (_keyboardKey.currentContext != null) {
      final renderBox = _keyboardKey.currentContext!.findRenderObject() as RenderBox;
      _keyboardHeight = renderBox.size.height;
    }
  }

  EdgeInsets _calculatePadding(double heightPx) {
    if (_cellHeight == null) {
      return const EdgeInsets.symmetric(horizontal: 5.0, vertical: 2.0);
    }
    final realHeight = heightPx - _sysKeyboardHeight - _keyboardHeight;
    final rows = (realHeight / _cellHeight!).floor();
    final extraSpace = realHeight - rows * _cellHeight!;
    final topBottom = max(0.0, extraSpace / 2.0);
    return EdgeInsets.only(left: 5.0, right: 5.0, top: topBottom, bottom: topBottom + _sysKeyboardHeight + _keyboardHeight);
  }

  /// Pastes clipboard text through TerminalModel so keyboard-only modifiers and
  /// mobile Enter normalization never alter clipboard data.
  Future<void> _pasteClipboardText() async {
    final model = _terminalModel;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || !mounted || _terminalTabs[model.terminalId] != model) return;
    if (model is MobileTerminalModel &&
        model.status != MobileTerminalStatus.ready) return;

    await model.pasteText(text);
    if (mounted && _terminalTabs[model.terminalId] == model) {
      model.terminalController.clearSelection();
    }
  }

  KeyEventResult _handleTerminalKeyEvent(FocusNode _, KeyEvent event) {
    final hardwareKeyboard = HardwareKeyboard.instance;
    final shouldPaste = shouldHandleTerminalPasteShortcut(
      platform: defaultTargetPlatform,
      logicalKey: event.logicalKey,
      isKeyDown: event is KeyDownEvent,
      isKeyRepeat: event is KeyRepeatEvent,
      controlPressed: hardwareKeyboard.isControlPressed,
      metaPressed: hardwareKeyboard.isMetaPressed,
      altPressed: hardwareKeyboard.isAltPressed,
      shiftPressed: hardwareKeyboard.isShiftPressed,
      modifierLockActive: _ctrlLocked || _altLocked,
    );
    if (!shouldPaste) return KeyEventResult.ignored;

    // Only locked virtual modifiers need interception. Without a lock, keep
    // xterm's default hardware paste behavior, including bracketed paste mode.
    unawaited(_pasteClipboardText());
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return WillPopScope(
      onWillPop: () async {
        clientClose(sessionId, _ffi);
        return false; // Prevent default back behavior
      },
      child: buildBody(),
    );
  }

  Widget _buildMobileBody() {
    final model = _terminalModel as MobileTerminalModel;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: SafeArea(
        child: AnimatedBuilder(
          animation: Listenable.merge([model, model.terminalController]),
          builder: (_, __) {
            final ready = model.status == MobileTerminalStatus.ready;
            final failed = model.status == MobileTerminalStatus.error;
            final exited = model.status == MobileTerminalStatus.closed;
            final systemVisible = MediaQuery.of(context).viewInsets.bottom > 0;
            final customVisible =
                _mobileKeyboardMode == MobileTerminalKeyboardMode.custom &&
                    !systemVisible;
            return LayoutBuilder(
                builder: (_, constraints) => Column(children: [
                      MobileTerminalToolbar(
                        title: _terminalTitle(_selectedTerminalId),
                        label: mobileTerminalLabel,
                        onSessions: () => unawaited(_showTerminalSessions()),
                        onCloseTab: () => unawaited(_closeTerminalTab()),
                        onBack: () => unawaited(_showTerminalSessions()),
                        onDesktop: () {
                          _setMobileKeyboard(
                              MobileTerminalKeyboardMode.compact);
                          connect(context, widget.id,
                              password: widget.password,
                              isSharedPassword: widget.isSharedPassword,
                              forceRelay: widget.forceRelay ?? false,
                              connToken: widget.connToken);
                        },
                      ),
                      if (_terminalTabs.length > 1)
                        MobileTerminalTabs(
                          terminalIds: _terminalTabs.keys.toList(),
                          selectedId: _selectedTerminalId,
                          title: (id) => _terminalNames[id] ?? '#${id + 1}',
                          onSelect: (id) =>
                              setState(() => _selectTerminalTab(id)),
                        ),
                      if (!ready)
                        Material(
                          color: mobileTerminalSurface,
                          child: Row(children: [
                            const SizedBox(width: 12),
                            Expanded(
                                child: Text(
                              failed && model.statusMessage.isNotEmpty
                                  ? model.statusMessage
                                  : _mobileStatusText(model),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: mobileTerminalForeground),
                            )),
                            if (failed || exited)
                              TextButton(
                                onPressed: exited
                                    ? _newTerminalTab
                                    : () => unawaited(
                                        model.openTerminal(force: true)),
                                child: Text(
                                    translate(exited ? 'New tab' : 'Retry')),
                              ),
                          ]),
                        ),
                      Expanded(
                        child: NotificationListener<ScrollStartNotification>(
                          onNotification: (notification) {
                            if (notification.dragDetails != null &&
                                !_editingCommand &&
                                (customVisible || systemVisible)) {
                              _setMobileKeyboard(
                                  MobileTerminalKeyboardMode.compact);
                            }
                            return false;
                          },
                          child: _buildTerminalViewForPlatform(
                            reportMouseInput: isAndroid,
                            reportTouchInput: isIOS,
                            terminal: model.terminal,
                            controller: model.terminalController,
                            focusNode: _terminalFocusNode,
                            textStyle: const TerminalStyle(
                                fontFamily: 'MobileTerminalMono', fontSize: 13),
                            theme: TerminalThemes.whiteOnBlack,
                            hardwareKeyboardOnly: _mobileKeyboardMode !=
                                    MobileTerminalKeyboardMode.system ||
                                _editingCommand,
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            backgroundOpacity: 1,
                            autofocus: !_editingCommand,
                            deleteDetection: isIOS,
                            shortcuts: platformTerminalShortcuts(),
                            onKeyEvent: terminalCopyHandler(
                                model.terminal, model.terminalController,
                                fallback: _handleTerminalKeyEvent),
                            onSecondaryTapDown: (_, __) {
                              if (model.terminalController.selection != null) {
                                unawaited(_copyTerminalSelection());
                              } else {
                                unawaited(_pasteClipboardText());
                              }
                            },
                          ),
                        ),
                      ),
                      MobileTerminalInputBar(
                        canCopy: model.terminalController.selection != null,
                        canInput: ready,
                        keyboardVisible: customVisible || systemVisible,
                        customKeyboard: _mobileKeyboardMode !=
                            MobileTerminalKeyboardMode.system,
                        editingCommand: _editingCommand,
                        showExtraKeys: _showTerminalExtraKeys,
                        ctrlLocked: _ctrlLocked,
                        altLocked: _altLocked,
                        commandController: _commandController,
                        commandFocusNode: _commandFocusNode,
                        label: mobileTerminalLabel,
                        onCopy: () => unawaited(_copyTerminalSelection()),
                        onPaste: () => unawaited(_pasteIntoCommandOrTerminal()),
                        onSelectAll: _selectAllTerminalText,
                        onKeyboard: () {
                          if (customVisible || systemVisible) {
                            _setMobileKeyboard(
                                MobileTerminalKeyboardMode.compact);
                          } else if (_editingCommand ||
                              _mobileKeyboardMode ==
                                  MobileTerminalKeyboardMode.system) {
                            _setMobileKeyboard(
                                MobileTerminalKeyboardMode.system);
                          } else {
                            _setMobileKeyboard(
                                MobileTerminalKeyboardMode.custom);
                          }
                        },
                        onSwitchKeyboard: () => _setMobileKeyboard(
                            _mobileKeyboardMode ==
                                    MobileTerminalKeyboardMode.system
                                ? MobileTerminalKeyboardMode.custom
                                : MobileTerminalKeyboardMode.system),
                        onCommand: _toggleCommandEditor,
                        onSend: () => unawaited(_submitCommand()),
                        onExtraKeys: _toggleMobileExtraKeys,
                        onKey: _sendMobileShortcut,
                      ),
                      if (customVisible)
                        SizedBox(
                          height: min(
                              238.0, max(150.0, constraints.maxHeight - 220)),
                          child: MobileTerminalKeyboard(
                            key: ValueKey(_selectedTerminalId),
                            enabled: ready,
                            label: mobileTerminalLabel,
                            onInput: _sendMobileKeyboardKey,
                          ),
                        ),
                    ]));
          },
        ),
      ),
    );
  }

  Widget buildBody() {
    final scaffold = Scaffold(
      resizeToAvoidBottomInset: !isWebDesktop,
      backgroundColor: isWebDesktop
          ? Theme.of(context).scaffoldBackgroundColor
          : Colors.black,
      body: !isWebDesktop ? _buildMobileBody() : Stack(
        children: [
          Positioned.fill(
            child: SafeArea(
              top: true,
              child: Padding(
                padding: EdgeInsets.only(
                    top: isWebDesktop ? 0 : MobileTerminalToolbar.height),
                child: LayoutBuilder(
                builder: (context, constraints) {
                  final heightPx = constraints.maxHeight;
                  return _buildTerminalViewForPlatform(
                    reportMouseInput: isWebDesktop || isAndroid,
                    reportTouchInput: isIOS,
                    terminal: _terminalModel.terminal,
                    controller: _terminalModel.terminalController,
                    focusNode: _terminalFocusNode,
                    textStyle: _getTerminalStyle(),
                    // The following comment is from xterm.dart source code:
                    // Workaround to detect delete key for platforms and IMEs that do not
                    // emit a hardware delete event. Preferred on mobile platforms. [false] by
                    // default.
                    //
                    // Android works fine without this workaround.
                    deleteDetection: isIOS,
                    shortcuts: platformTerminalShortcuts(),
                    onKeyEvent: terminalCopyHandler(
                      _terminalModel.terminal,
                      _terminalModel.terminalController,
                      fallback: _handleTerminalKeyEvent,
                    ),
                    padding: _calculatePadding(heightPx),
                    onSecondaryTapDown: (details, offset) async {
                      final selection = _terminalModel.terminalController.selection;
                      if (selection != null) {
                        final text = _terminalModel.terminal.buffer.getText(selection);
                        _terminalModel.terminalController.clearSelection();
                        await Clipboard.setData(ClipboardData(text: text));
                      } else {
                        await _pasteClipboardText();
                      }
                    },
                  );
                },
                ),
              ),
            ),
          ),
          if (_showTerminalExtraKeys) _buildFloatingKeyboard(),
        ],
      ),
    );

    // Add iOS edge swipe gesture to exit (similar to Android back button)
    if (isIOS && isWebDesktop) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final screenWidth = constraints.maxWidth;
          // Base thresholds on screen width but clamp to reasonable logical pixel ranges
          // Edge detection region: ~10% of width, clamped between 20 and 80 logical pixels
          final edgeThreshold = (screenWidth * 0.1).clamp(20.0, 80.0);
          // Required horizontal movement: ~25% of width, clamped between 80 and 300 logical pixels
          final swipeThreshold = (screenWidth * 0.25).clamp(80.0, 300.0);

          return RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: <Type, GestureRecognizerFactory>{
              HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
                () => HorizontalDragGestureRecognizer(
                  debugOwner: this,
                  // Only respond to touch input, exclude mouse/trackpad
                  supportedDevices: kTouchBasedDeviceKinds,
                ),
                (HorizontalDragGestureRecognizer instance) {
                  instance
                    // Capture initial touch-down position (before touch slop)
                    ..onDown = (details) {
                      _swipeStartX = details.localPosition.dx;
                      _swipeCurrentX = details.localPosition.dx;
                    }
                    ..onUpdate = (details) {
                      _swipeCurrentX = details.localPosition.dx;
                    }
                    ..onEnd = (details) {
                      // Check if swipe started from left edge and moved right
                      if (_swipeStartX < edgeThreshold && (_swipeCurrentX - _swipeStartX) > swipeThreshold) {
                        clientClose(sessionId, _ffi);
                      }
                      _swipeStartX = 0;
                      _swipeCurrentX = 0;
                    }
                    ..onCancel = () {
                      _swipeStartX = 0;
                      _swipeCurrentX = 0;
                    };
                },
              ),
            },
            child: scaffold,
          );
        },
      );
    }

    return scaffold;
  }

  Widget _buildFloatingKeyboard() {
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      left: 0,
      right: 0,
      bottom: _sysKeyboardHeight,
      child: Container(
        key: _keyboardKey,
        color: Theme.of(context).scaffoldBackgroundColor,
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Row 1 follows the latest reviewed PR layout.
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: _buildKeyboardKeyButtons(terminalKeyboardRow1Keys),
            ),
            // Row 2 ends with the full-width Row3 collapse/expand toggle.
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ..._buildKeyboardKeyButtons(terminalKeyboardRow2Keys),
                const SizedBox(width: terminalKeyboardKeySpacing),
                _buildCollapseButton(),
              ],
            ),
            // Row 3 restores paging keys and trailing alignment placeholders.
            if (_row3Expanded)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ..._buildKeyboardKeyButtons(terminalKeyboardRow3Keys),
                  for (var i = 0;
                      i < terminalKeyboardRow3TrailingPlaceholderCount;
                      i++) ...[
                    const SizedBox(width: terminalKeyboardKeySpacing),
                    const SizedBox(width: terminalKeyboardKeyWidth),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  // Ctrl toggle button with highlighted locked state
  Widget _buildCtrlKeyButton() {
    return _buildModifierToggleButton(
      text: 'Ctrl',
      semanticsLabel: 'Ctrl',
      isLocked: _ctrlLocked,
      onPressed: () => setState(() => _ctrlLocked = !_ctrlLocked),
    );
  }

  // Alt toggle button with highlighted locked state
  Widget _buildAltKeyButton() {
    return _buildModifierToggleButton(
      text: 'Alt',
      semanticsLabel: 'Alt',
      isLocked: _altLocked,
      onPressed: () => setState(() => _altLocked = !_altLocked),
    );
  }

  // Collapse/expand toggle button for Row3
  void _toggleRow3Expanded() {
    final willExpand = !_row3Expanded;
    final shouldClearModifiers = shouldClearTerminalModifiersWhenRow3Collapses(
      wasExpanded: _row3Expanded,
      willExpand: willExpand,
      ctrlLocked: _ctrlLocked,
      altLocked: _altLocked,
    );
    setState(() {
      _row3Expanded = willExpand;
      if (shouldClearModifiers) {
        _ctrlLocked = false;
        _altLocked = false;
      }
    });
    mainSetLocalBoolOption(kOptionShowTerminalCtrlKeys, willExpand);

    // The floating keyboard height changes after Row3 is inserted/removed.
    // Re-measure on the next frame so terminal padding uses the new height.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_showTerminalExtraKeys) return;
      setState(() {
        _updateKeyboardHeight();
      });
    });
  }

  Widget _buildCollapseButton() {
    return Semantics(
      label: translate('Show terminal extra keys'),
      toggled: _row3Expanded,
      child: ElevatedButton(
        onPressed: _toggleRow3Expanded,
        child: Text(_row3Expanded ? '∧' : '∨'),
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(terminalKeyboardKeyWidth, 32),
          padding: EdgeInsets.zero,
          textStyle: const TextStyle(fontSize: 12),
          backgroundColor:
              Theme.of(context).colorScheme.surfaceContainerHighest,
          foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// Builds a fixed-width key sequence with the reviewed 2dp spacing.
  List<Widget> _buildKeyboardKeyButtons(List<String> labels) {
    return [
      for (var i = 0; i < labels.length; i++) ...[
        _buildKeyButton(labels[i]),
        if (i < labels.length - 1)
          const SizedBox(width: terminalKeyboardKeySpacing),
      ],
    ];
  }

  /// Build a modifier toggle button (Ctrl/Alt) with one-shot behavior.
  /// When [isLocked] is true, the button highlights in blue and the next
  /// single-character input is mapped to its modified equivalent.
  Widget _buildModifierToggleButton({
    required String text,
    required String semanticsLabel,
    required bool isLocked,
    required VoidCallback onPressed,
  }) {
    return Semantics(
      // Ctrl and Alt are technical key names and intentionally stay unchanged.
      label: semanticsLabel,
      toggled: isLocked,
      child: ElevatedButton(
        onPressed: onPressed,
        child: Text(text),
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(terminalKeyboardKeyWidth, 32),
          padding: EdgeInsets.zero,
          textStyle: const TextStyle(fontSize: 12),
          backgroundColor: isLocked
              ? Colors.blue
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          foregroundColor: isLocked
              ? Colors.white
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildKeyButton(String label) {
    if (label == 'Ctrl') return _buildCtrlKeyButton();
    if (label == 'Alt') return _buildAltKeyButton();

    return ElevatedButton(
      onPressed: () {
        _sendKeyToTerminal(label);
      },
      child: Text(label),
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(terminalKeyboardKeyWidth, 32),
        padding: EdgeInsets.zero,
        textStyle: const TextStyle(fontSize: 12),
        backgroundColor:
            Theme.of(context).colorScheme.surfaceContainerHighest,
        foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }

  void _sendKeyToTerminal(String key) {
    String send;

    switch (key) {
      case 'Esc':
        send = '\x1B';
        break;
      case 'Tab':
        send = '\t';
        break;
      case 'Ctrl+C':
        send = '\x03';
        break;

      case '↑':
        send = '\x1B[A';
        break;
      case '↓':
        send = '\x1B[B';
        break;
      case '→':
        send = '\x1B[C';
        break;
      case '←':
        send = '\x1B[D';
        break;

      case 'Home':
        send = '\x1B[H';
        break;
      case 'End':
        send = '\x1B[F';
        break;
      case 'PgUp':
        send = '\x1B[5~';
        break;
      case 'PgDn':
        send = '\x1B[6~';
        break;

      default:
        send = key;
        break;
    }

    _terminalModel.sendVirtualKey(send);
  }

  // https://github.com/TerminalStudio/xterm.dart/issues/42#issuecomment-877495472
  // https://github.com/TerminalStudio/xterm.dart/issues/198#issuecomment-2526548458
  TerminalStyle _getTerminalStyle() {
    return isWeb
        ? TerminalStyle(
            fontFamily: _robotoMonoFontFamily,
            fontSize: 14,
          )
        : const TerminalStyle();
  }

  @override
  bool get wantKeepAlive => true;
}
