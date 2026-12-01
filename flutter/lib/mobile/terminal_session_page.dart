import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'mobile_terminal_model.dart';

class MobileTerminalSessionPage extends StatefulWidget {
  const MobileTerminalSessionPage({
    super.key,
    required this.deviceName,
    required this.models,
    required this.title,
    required this.subtitle,
    required this.label,
    required this.onRename,
    required this.onTerminate,
    required this.keepSessions,
    required this.onKeepSessions,
    required this.onExitConnection,
  });

  final String deviceName;
  final Iterable<MobileTerminalModel> Function() models;
  final String Function(int) title;
  final String Function(MobileTerminalModel) subtitle;
  final String Function(String) label;
  final Future<void> Function(int) onRename;
  final Future<void> Function(int) onTerminate;
  final bool Function() keepSessions;
  final Future<void> Function() onKeepSessions;
  final VoidCallback onExitConnection;

  @override
  State<MobileTerminalSessionPage> createState() =>
      _MobileTerminalSessionPageState();
}

class _MobileTerminalSessionPageState extends State<MobileTerminalSessionPage> {
  Future<void> _action(int id, String action) async {
    if (action == 'rename') await widget.onRename(id);
    if (action == 'terminate') await widget.onTerminate(id);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final models = widget.models().toList();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Theme(
        data: ThemeData.light()
            .copyWith(scaffoldBackgroundColor: const Color(0xFFF1F4F7)),
        child: Scaffold(
          backgroundColor: const Color(0xFFF1F4F7),
          body: SafeArea(
              child: Column(children: [
            SizedBox(
                height: 44,
                child: Row(children: [
                  IconButton(
                    tooltip: widget.label('Close connection'),
                    onPressed: widget.onExitConnection,
                    icon: const Icon(Icons.close, color: Color(0xFF151A23)),
                  ),
                  Expanded(
                      child: Center(
                          child: Text(
                    widget.deviceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w600),
                  ))),
                  TextButton(
                    onPressed: () => Navigator.pop(context, -1),
                    style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF4A79F4)),
                    child: Text(widget.label('Create session')),
                  ),
                ])),
            Expanded(
                child: AnimatedBuilder(
              animation: Listenable.merge(models),
              builder: (_, __) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                children: [
                  for (final model in models)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.pop(context, model.terminalId),
                          child: SizedBox(
                              height: 64,
                              child: Row(children: [
                                const SizedBox(width: 16),
                                Expanded(
                                    child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(widget.title(model.terminalId),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 16,
                                            color: Colors.black87)),
                                    const SizedBox(height: 4),
                                    Text(widget.subtitle(model),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            color: Colors.black45)),
                                  ],
                                )),
                                PopupMenuButton<String>(
                                  position: PopupMenuPosition.under,
                                  offset: const Offset(0, 4),
                                  menuPadding: EdgeInsets.zero,
                                  constraints:
                                      const BoxConstraints.tightFor(width: 180),
                                  tooltip: widget.label('Session actions'),
                                  color: Colors.white,
                                  surfaceTintColor: Colors.transparent,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10)),
                                  icon: const Icon(Icons.more_horiz, size: 22),
                                  onSelected: (action) =>
                                      _action(model.terminalId, action),
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                        height: 44,
                                        value: 'rename',
                                        child: Row(children: [
                                          const Icon(Icons.edit_outlined,
                                              size: 18),
                                          const SizedBox(width: 8),
                                          Flexible(
                                              child:
                                                  Text(widget.label('Rename'))),
                                        ])),
                                    const PopupMenuDivider(height: 1),
                                    PopupMenuItem(
                                        height: 44,
                                        value: 'terminate',
                                        child: Row(children: [
                                          const Icon(
                                              Icons.remove_circle_outline,
                                              color: Color(0xFFFF4D3A),
                                              size: 18),
                                          const SizedBox(width: 8),
                                          Flexible(
                                              child: Text(
                                                  widget.label(
                                                      'Terminate session'),
                                                  style: const TextStyle(
                                                      color:
                                                          Color(0xFFFF4D3A)))),
                                        ])),
                                  ],
                                ),
                              ])),
                        ),
                      ),
                    ),
                ],
              ),
            )),
            CheckboxListTile(
              value: widget.keepSessions(),
              activeColor: const Color(0xFF4A79F4),
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(widget.label('Keep terminal sessions on disconnect'),
                  style: const TextStyle(fontSize: 13, color: Colors.black54)),
              onChanged: (_) async {
                await widget.onKeepSessions();
                if (mounted) setState(() {});
              },
            ),
          ])),
        ),
      ),
    );
  }
}
