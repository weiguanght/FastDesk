import 'dart:async';

import 'package:flutter/material.dart';

class MobileTerminalKeyInput {
  const MobileTerminalKeyInput(this.key,
      {this.ctrl = false,
      this.alt = false,
      this.shift = false,
      this.meta = false});

  final String key;
  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool meta;
}

enum MobileTerminalKeyboardMode { compact, custom, system }

class MobileTerminalKeyboard extends StatefulWidget {
  const MobileTerminalKeyboard({
    super.key,
    required this.enabled,
    required this.label,
    required this.onInput,
  });

  final bool enabled;
  final String Function(String) label;
  final ValueChanged<MobileTerminalKeyInput> onInput;

  @override
  State<MobileTerminalKeyboard> createState() => _MobileTerminalKeyboardState();
}

class _MobileTerminalKeyboardState extends State<MobileTerminalKeyboard> {
  final _pages = PageController();
  final _modifiers = <String>{};
  bool _combine = false;
  bool _caps = false;
  int _page = 0;

  static const _keyColor = Color(0xFF28282E);
  static const _blue = Color(0xFF709AF8);
  static const _symbols = [
    ['-', '_'],
    ['=', '+'],
    ['[', '{'],
    [']', '}'],
    [r'\', '|'],
    [';', ':'],
    ["'", '"'],
    [',', '<'],
    ['.', '>'],
    ['/', '?'],
  ];
  static const _shiftedDigits = [
    '!',
    '@',
    '#',
    r'$',
    '%',
    '^',
    '&',
    '*',
    '(',
    ')'
  ];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MobileTerminalKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _modifiers.clear();
  }

  void _input(String key) {
    if (!widget.enabled) return;
    widget.onInput(MobileTerminalKeyInput(key,
        ctrl: _modifiers.contains('Ctrl'),
        alt: _modifiers.contains('Alt'),
        shift: _modifiers.contains('Shift'),
        meta: _modifiers.contains('Meta')));
    if (!_combine && _modifiers.isNotEmpty) {
      setState(_modifiers.clear);
    }
  }

  Widget _key(String label, String value,
          {int flex = 1, bool enabled = true, bool repeat = false}) =>
      Expanded(
        flex: flex,
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: _TerminalKeyCap(
            label: label,
            enabled: widget.enabled && enabled,
            repeat: repeat,
            color: _keyColor,
            onInput: () => _input(value),
            tooltip: enabled ? null : widget.label('Not supported by terminal'),
          ),
        ),
      );

  Widget _row(List<Widget> keys) => Expanded(child: Row(children: keys));

  Widget _letters(String letters) => _row([
        for (final letter in letters.split(''))
          _key(
              letter,
              _caps != _modifiers.contains('Shift')
                  ? letter
                  : letter.toLowerCase()),
      ]);

  Widget _firstPage() => Column(children: [
        _row([
          for (final pair in _symbols)
            _key('${pair[1]}\n${pair[0]}',
                pair[_modifiers.contains('Shift') ? 1 : 0]),
        ]),
        _row([
          for (var i = 0; i < 10; i++)
            _key(
                '${(i + 1) % 10}',
                _modifiers.contains('Shift')
                    ? _shiftedDigits[i]
                    : '${(i + 1) % 10}'),
        ]),
        _letters('QWERTYUIOP'),
        _row([
          for (final letter in 'ASDFGHJKL'.split(''))
            _key(
                letter,
                _caps != _modifiers.contains('Shift')
                    ? letter
                    : letter.toLowerCase()),
          _key('⌫', 'Backspace', repeat: true),
        ]),
        _row([
          for (final letter in 'ZXCVBNM'.split(''))
            _key(
                letter,
                _caps != _modifiers.contains('Shift')
                    ? letter
                    : letter.toLowerCase(),
                flex: 2),
          _key('Space', ' ', flex: 3),
          _key('Enter', 'Enter', flex: 3),
        ]),
      ]);

  Widget _secondPage() => Column(children: [
        _row([
          _key('Esc', 'Esc'),
          _key('Tab', 'Tab'),
          _key('~ `', _modifiers.contains('Shift') ? '~' : '`'),
          _key('PrtScr', 'PrtScr', enabled: false),
          _key('ScrLK', 'ScrLK', enabled: false),
          _key('Pause', 'Pause', enabled: false),
        ]),
        _row([
          _key('F1', 'F1'),
          _key('F2', 'F2'),
          _key('F3', 'F3'),
          _key('Ins', 'Ins'),
          _key('Home', 'Home'),
          _key('PgUp', 'PgUp'),
        ]),
        _row([
          _key('F4', 'F4'),
          _key('F5', 'F5'),
          _key('F6', 'F6'),
          _key('Del', 'Del', repeat: true),
          _key('End', 'End'),
          _key('PgDn', 'PgDn'),
        ]),
        _row([
          _key('F7', 'F7'),
          _key('F8', 'F8'),
          _key('F9', 'F9'),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: _TerminalKeyCap(
                label: 'Caps',
                enabled: widget.enabled,
                color: _caps ? const Color(0xFF384E75) : _keyColor,
                selected: _caps,
                onInput: () => setState(() => _caps = !_caps),
              ),
            ),
          ),
          _key('▲', '↑', flex: 2, repeat: true),
        ]),
        _row([
          _key('F10', 'F10'),
          _key('F11', 'F11'),
          _key('F12', 'F12'),
          _key('◀', '←', repeat: true),
          _key('▼', '↓', repeat: true),
          _key('▶', '→', repeat: true),
        ]),
      ]);

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (_, constraints) {
        final headerHeight = constraints.maxHeight < 210 ? 36.0 : 48.0;
        return Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
          child: Column(children: [
            SizedBox(
              height: headerHeight,
              child: Row(children: [
                SizedBox(
                  width: constraints.maxWidth < 350 ? 106 : 126,
                  child: InkWell(
                    onTap: widget.enabled
                        ? () => setState(() {
                              _combine = !_combine;
                              _modifiers.clear();
                            })
                        : null,
                    child: Row(children: [
                      SizedBox(
                          width: 26,
                          child: Checkbox(
                            value: _combine,
                            activeColor: _blue,
                            side: const BorderSide(color: Colors.white70),
                            onChanged: widget.enabled
                                ? (value) => setState(() {
                                      _combine = value ?? false;
                                      _modifiers.clear();
                                    })
                                : null,
                          )),
                      Expanded(
                          child: Text(
                        widget.label('Combination mode'),
                        maxLines: 1,
                        style: TextStyle(
                            fontSize: 14,
                            color: _combine ? _blue : Colors.white),
                      )),
                    ]),
                  ),
                ),
                for (final modifier in ['Ctrl', 'Shift', 'Alt', 'Meta'])
                  Expanded(
                      child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: _TerminalKeyCap(
                      label: modifier == 'Meta' ? '⊞' : modifier,
                      tooltip: modifier == 'Meta'
                          ? widget.label('Meta uses terminal Alt semantics')
                          : null,
                      enabled: widget.enabled,
                      selected: _modifiers.contains(modifier),
                      outlined: _combine,
                      color: _modifiers.contains(modifier)
                          ? const Color(0xFF384E75)
                          : _keyColor,
                      onInput: () => setState(() {
                        if (!_modifiers.remove(modifier)) {
                          _modifiers.add(modifier);
                        }
                      }),
                    ),
                  )),
              ]),
            ),
            Expanded(
                child: PageView(
              controller: _pages,
              onPageChanged: (page) => setState(() => _page = page),
              children: [_firstPage(), _secondPage()],
            )),
            SizedBox(
                height: 20,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var page = 0; page < 2; page++)
                      Semantics(
                        label: '${widget.label('Keyboard page')} ${page + 1}',
                        selected: _page == page,
                        button: true,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _pages.animateToPage(page,
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOut),
                          child: SizedBox(
                            width: 30,
                            height: 20,
                            child: Center(
                                child: Container(
                              width: 22,
                              height: 4,
                              decoration: BoxDecoration(
                                color: _page == page
                                    ? Colors.white
                                    : Colors.white38,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            )),
                          ),
                        ),
                      ),
                  ],
                )),
          ]),
        );
      });
}

class _TerminalKeyCap extends StatefulWidget {
  const _TerminalKeyCap(
      {required this.label,
      required this.enabled,
      required this.color,
      required this.onInput,
      this.repeat = false,
      this.selected = false,
      this.outlined = false,
      this.tooltip});

  final String label;
  final bool enabled;
  final Color color;
  final VoidCallback onInput;
  final bool repeat;
  final bool selected;
  final bool outlined;
  final String? tooltip;

  @override
  State<_TerminalKeyCap> createState() => _TerminalKeyCapState();
}

class _TerminalKeyCapState extends State<_TerminalKeyCap> {
  Timer? _repeat;
  bool _pressed = false;

  void _press(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  void _stop() {
    _repeat?.cancel();
    _repeat = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _TerminalKeyCap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _stop();
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cap = Semantics(
      button: true,
      enabled: widget.enabled,
      selected: widget.selected,
      label: widget.label,
      child: GestureDetector(
        onTap: widget.enabled ? widget.onInput : null,
        onTapDown: widget.enabled ? (_) => _press(true) : null,
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onLongPressStart: widget.enabled && widget.repeat
            ? (_) {
                _press(true);
                widget.onInput();
                _repeat = Timer.periodic(const Duration(milliseconds: 80), (_) {
                  if (widget.enabled) widget.onInput();
                });
              }
            : null,
        onLongPressEnd: (_) {
          _stop();
          _press(false);
        },
        onLongPressCancel: () {
          _stop();
          _press(false);
        },
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _pressed ? const Color(0xFF454547) : widget.color,
            borderRadius: BorderRadius.circular(4),
            border: widget.outlined || widget.selected
                ? Border.all(color: const Color(0xFF709AF8))
                : null,
          ),
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Text(widget.label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 16,
                        height: widget.label.contains('\n') ? 0.9 : null,
                        color: widget.enabled ? Colors.white : Colors.white30)),
              )),
        ),
      ),
    );
    return widget.tooltip == null
        ? cap
        : Tooltip(message: widget.tooltip!, child: cap);
  }
}
