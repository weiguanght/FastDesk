import 'package:flutter/material.dart';

const mobileTerminalSurface = Color(0xFF2C2C2D);
const mobileTerminalForeground = Color(0xFFE6EAF0);

class MobileTerminalToolbar extends StatelessWidget {
  const MobileTerminalToolbar({
    super.key,
    required this.title,
    required this.label,
    required this.onSessions,
    required this.onDesktop,
    required this.onCloseTab,
    required this.onBack,
  });

  static const height = 44.0;
  final String title;
  final String Function(String) label;
  final VoidCallback onSessions;
  final VoidCallback onDesktop;
  final VoidCallback onCloseTab;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black,
        child: SizedBox(
          height: height,
          child: Stack(children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 96),
                child: InkWell(
                  onTap: onSessions,
                  child: Center(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: mobileTerminalForeground, fontSize: 18))),
                ),
              ),
            ),
            Row(children: [
              IconButton(
                tooltip: label('Terminal sessions'),
                color: mobileTerminalForeground,
                onPressed: onBack,
                icon: const Icon(Icons.chevron_left),
              ),
              const Spacer(),
              IconButton(
                tooltip: label('Remote desktop'),
                color: mobileTerminalForeground,
                onPressed: onDesktop,
                icon: const Icon(Icons.desktop_windows_outlined, size: 23),
              ),
              PopupMenuButton<String>(
                position: PopupMenuPosition.under,
                offset: const Offset(0, 4),
                menuPadding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 180),
                iconColor: mobileTerminalForeground,
                color: Colors.white,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                onSelected: (action) {
                  if (action == 'close') onCloseTab();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    height: 44,
                    value: 'close',
                    child: Row(children: [
                      const Icon(Icons.remove_circle_outline,
                          color: Color(0xFFFF4D3A), size: 18),
                      const SizedBox(width: 8),
                      Flexible(
                          child: Text(label('Terminate session'),
                              style:
                                  const TextStyle(color: Color(0xFFFF4D3A)))),
                    ]),
                  ),
                ],
              ),
            ]),
          ]),
        ),
      );
}

class MobileTerminalTabs extends StatelessWidget {
  const MobileTerminalTabs({
    super.key,
    required this.terminalIds,
    required this.selectedId,
    required this.title,
    required this.onSelect,
  });

  final List<int> terminalIds;
  final int selectedId;
  final String Function(int) title;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black,
        child: SizedBox(
          height: 36,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final id in terminalIds)
                InkWell(
                  onTap: () => onSelect(id),
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 64),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: id == selectedId
                              ? Colors.lightBlueAccent
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Text(title(id),
                        style: TextStyle(
                            color: id == selectedId
                                ? Colors.lightBlueAccent
                                : mobileTerminalForeground)),
                  ),
                ),
            ]),
          ),
        ),
      );
}
