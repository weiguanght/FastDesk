import '../common.dart';
import '../consts.dart';
import '../models/platform_model.dart';

// Mobile-only labels live with the rebuilt Flutter UI, including when an IPA
// reuses a native core whose translation table predates these controls.
String mobileTerminalLabel(String key) {
  final translated = translate(key);
  if (translated != key) return translated;
  final language = bind.mainGetLocalOption(key: kCommConfKeyLang);
  final locale = (language.isEmpty || language == 'default'
          ? localeName : language)
      .toLowerCase().replaceAll('-', '_');
  if (!locale.startsWith('zh')) return key;
  final traditional =
      locale.contains('tw') || locale.contains('hk') || locale.contains('hant');
  final text = _chinese[key];
  return text == null ? key : text[traditional ? 1 : 0];
}

const _chinese = {
  'Return and keep sessions': ['返回并保留会话', '返回並保留工作階段'],
  'Close connection': ['断开连接', '中斷連線'],
  'Terminal sessions': ['终端会话', '終端工作階段'],
  'Terminate session': ['终止会话', '終止工作階段'],
  'Terminate this shell? Its running commands cannot be restored.': [
    '终止此 Shell？其中运行的命令将无法恢复。',
    '終止此 Shell？其中執行的命令將無法恢復。'
  ],
  'Enter command': ['输入命令，点发送执行', '輸入命令，點傳送執行'],
  'Edit command': ['编辑命令', '編輯命令'],
  'Direct terminal input': ['直接终端输入', '直接終端輸入'],
  'Hide keyboard': ['收起键盘', '收起鍵盤'],
  'Show keyboard': ['显示键盘', '顯示鍵盤'],
  'Use system keyboard': ['切换系统键盘', '切換系統鍵盤'],
  'Use custom keyboard': ['切换终端键盘', '切換終端鍵盤'],
  'Combination mode': ['组合键模式', '組合鍵模式'],
  'Keyboard page': ['键盘页', '鍵盤頁'],
  'Meta uses terminal Alt semantics': [
    'Meta 使用终端 Alt 语义（文字加 Esc 前缀），不是系统 Windows 键',
    'Meta 使用終端 Alt 語義（文字加 Esc 前綴），不是系統 Windows 鍵'
  ],
  'Not supported by terminal': ['终端不支持此按键', '終端不支援此按鍵'],
  'Clipboard and terminal tools': ['剪贴板与终端工具', '剪貼簿與終端工具'],
  'Create session': ['创建会话', '建立工作階段'],
  'Session actions': ['会话操作', '工作階段操作'],
  'Attached locally': ['本机连接时间', '本機連線時間'],
  'Remote desktop': ['远程桌面', '遠端桌面'],
  'Keep terminal sessions on disconnect': ['断开连接时保留终端会话', '中斷連線時保留終端工作階段'],
  'Shell exited': ['Shell 已退出', 'Shell 已結束'],
  'Exit code': ['退出码', '結束代碼'],
  'Reconnecting...': ['正在恢复终端…', '正在恢復終端…'],
  'Session names are saved on this device only.': [
    '会话名称仅保存在本机。',
    '工作階段名稱僅儲存在本機。'
  ],
};
