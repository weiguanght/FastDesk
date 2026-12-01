import 'package:flutter/material.dart';

import 'terminal_toolbar.dart';

class MobileTerminalInputBar extends StatelessWidget {
  const MobileTerminalInputBar({
    super.key,
    required this.canCopy,
    required this.canInput,
    required this.keyboardVisible,
    required this.customKeyboard,
    required this.editingCommand,
    required this.showExtraKeys,
    required this.ctrlLocked,
    required this.altLocked,
    required this.commandController,
    required this.commandFocusNode,
    required this.label,
    required this.onCopy,
    required this.onPaste,
    required this.onSelectAll,
    required this.onKeyboard,
    required this.onSwitchKeyboard,
    required this.onCommand,
    required this.onSend,
    required this.onExtraKeys,
    required this.onKey,
  });

  final bool canCopy;
  final bool canInput;
  final bool keyboardVisible;
  final bool customKeyboard;
  final bool editingCommand;
  final bool showExtraKeys;
  final bool ctrlLocked;
  final bool altLocked;
  final TextEditingController commandController;
  final FocusNode commandFocusNode;
  final String Function(String) label;
  final VoidCallback onCopy;
  final VoidCallback onPaste;
  final VoidCallback onSelectAll;
  final VoidCallback onKeyboard;
  final VoidCallback onSwitchKeyboard;
  final VoidCallback onCommand;
  final VoidCallback onSend;
  final VoidCallback onExtraKeys;
  final ValueChanged<String> onKey;

  static const _keys = [
    '↑',
    '↓',
    '←',
    '→',
    'Ctrl+C',
    'Ctrl+D',
    'Tab',
    'Esc',
    'Ctrl',
    'Alt',
    'Ctrl+Z',
    'Enter',
    '/',
    '|',
    r'\',
    '~',
    '-'
  ];

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Material(
          color: mobileTerminalSurface,
          borderRadius: BorderRadius.circular(28),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              if (editingCommand)
                Expanded(
                    child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: TextField(
                    controller: commandController,
                    focusNode: commandFocusNode,
                    minLines: 1,
                    maxLines: 3,
                    keyboardType: TextInputType.multiline,
                    keyboardAppearance: Brightness.dark,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: label('Enter command'),
                      hintStyle: const TextStyle(color: Colors.white54),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 8),
                    ),
                  ),
                ))
              else
                Expanded(
                    child: SizedBox(
                  height: 56,
                  child: showExtraKeys
                      ? SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(children: [
                            for (final key in _keys)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 2),
                                child: TextButton(
                                  onPressed: canInput ? () => onKey(key) : null,
                                  style: TextButton.styleFrom(
                                    minimumSize:
                                        Size(key.length > 2 ? 54 : 32, 34),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    foregroundColor: Colors.white,
                                    disabledForegroundColor: Colors.white30,
                                    backgroundColor:
                                        (key == 'Ctrl' && ctrlLocked) ||
                                                (key == 'Alt' && altLocked)
                                            ? const Color(0xFF384E75)
                                            : const Color(0xFF454547),
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8)),
                                    textStyle: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(fontSize: 12),
                                  ),
                                  child: Text(key),
                                ),
                              ),
                          ]),
                        )
                      : const SizedBox.shrink(),
                )),
              _clipboardMenu(),
              if (editingCommand)
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: commandController,
                  builder: (_, value, __) => _action(
                      Icons.send_outlined,
                      'Send',
                      canInput && value.text.trim().isNotEmpty ? onSend : null),
                )
              else
                _action(Icons.edit_note_outlined, 'Edit command', onCommand),
              _action(
                  editingCommand ? Icons.terminal : Icons.keyboard_outlined,
                  editingCommand
                      ? 'Direct terminal input'
                      : customKeyboard
                          ? 'Use system keyboard'
                          : 'Use custom keyboard',
                  editingCommand ? onCommand : onSwitchKeyboard),
              _action(
                  keyboardVisible ? Icons.expand_more : Icons.expand_less,
                  keyboardVisible ? 'Hide keyboard' : 'Show keyboard',
                  onKeyboard),
            ]),
          ),
        ),
      );

  Widget _clipboardMenu() => SizedBox(
        width: 38,
        height: 56,
        child: PopupMenuButton<String>(
          tooltip: label('Clipboard and terminal tools'),
          padding: EdgeInsets.zero,
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          icon: const Icon(Icons.content_paste_outlined,
              color: Colors.white, size: 20),
          onSelected: (action) {
            if (action == 'copy') onCopy();
            if (action == 'paste') onPaste();
            if (action == 'all') onSelectAll();
            if (action == 'keys') onExtraKeys();
          },
          itemBuilder: (_) => [
            PopupMenuItem(
                value: 'copy',
                enabled: canCopy,
                child: Text(label('Copy to clipboard'),
                    style: TextStyle(
                        color: canCopy ? Colors.black87 : Colors.black26))),
            PopupMenuItem(
                value: 'paste',
                enabled: editingCommand || canInput,
                child: Text(label('Paste'),
                    style: TextStyle(
                        color: editingCommand || canInput
                            ? Colors.black87
                            : Colors.black26))),
            PopupMenuItem(
                value: 'all',
                child: Text(label('Select All'),
                    style: const TextStyle(color: Colors.black87))),
            const PopupMenuDivider(),
            CheckedPopupMenuItem(
                value: 'keys',
                checked: showExtraKeys,
                child: Text(label('Show terminal extra keys'),
                    style: const TextStyle(color: Colors.black87))),
          ],
        ),
      );

  Widget _action(IconData icon, String text, VoidCallback? onPressed) =>
      SizedBox(
        width: 38,
        height: 56,
        child: IconButton(
          tooltip: label(text),
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          icon: Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(
                color: Color(0xFF454547), shape: BoxShape.circle),
            child: Icon(icon,
                size: 21,
                color: onPressed == null ? Colors.white30 : Colors.white),
          ),
        ),
      );
}
