import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_info.dart';
import '../app_state.dart';
import '../l10n.dart';
import '../models.dart';
import 'theme.dart';
import 'util.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.state});

  final AppState state;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _downloadDir;
  late final TextEditingController _downloadLimit;
  late final TextEditingController _uploadLimit;
  late final TextEditingController _seedValue;
  late final TextEditingController _proxyUrl;
  late final TextEditingController _metaTimeout;
  late final TextEditingController _trackers;

  late bool _dlLimited;
  late bool _ulLimited;
  late String _seedMode; // stop | ratio | time
  late bool _dht;
  late bool _upnp;
  late bool _clipboard;
  late String _theme;
  late String _language;

  Timer? _debounce;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    final c = state.config;
    _downloadDir = TextEditingController(text: c.downloadDir);
    _dlLimited = c.downloadRateLimit > 0;
    _ulLimited = c.uploadRateLimit > 0;
    _downloadLimit = TextEditingController(
      text: _dlLimited ? (c.downloadRateLimit ~/ 1024).toString() : '2048',
    );
    _uploadLimit = TextEditingController(
      text: _ulLimited ? (c.uploadRateLimit ~/ 1024).toString() : '512',
    );
    if (c.seedRatioLimit > 0) {
      _seedMode = 'ratio';
      _seedValue = TextEditingController(text: c.seedRatioLimit.toString());
    } else if (c.seedTimeLimitMin > 0) {
      _seedMode = 'time';
      _seedValue = TextEditingController(text: c.seedTimeLimitMin.toString());
    } else {
      _seedMode = 'stop';
      _seedValue = TextEditingController(text: '1.0');
    }
    _proxyUrl = TextEditingController(text: c.proxyUrl);
    _metaTimeout = TextEditingController(text: c.metaTimeoutSec.toString());
    _trackers = TextEditingController(text: c.trackers.join('\n'));
    _dht = c.enableDht;
    _upnp = c.enableUpnp;
    _clipboard = c.clipboardWatch;
    _theme = c.theme;
    _language = c.language;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _downloadDir.dispose();
    _downloadLimit.dispose();
    _uploadLimit.dispose();
    _seedValue.dispose();
    _proxyUrl.dispose();
    _metaTimeout.dispose();
    _trackers.dispose();
    super.dispose();
  }

  void _scheduleSave({bool immediate = false}) {
    _debounce?.cancel();
    if (immediate) {
      _persist();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 550), _persist);
  }

  Future<void> _persist() async {
    final dir = _downloadDir.text.trim();
    if (dir.isEmpty) return;

    final dlKb = _dlLimited ? (int.tryParse(_downloadLimit.text.trim()) ?? 0) : 0;
    final ulKb = _ulLimited ? (int.tryParse(_uploadLimit.text.trim()) ?? 0) : 0;

    var seedRatio = 0.0;
    var seedTime = 0;
    if (_seedMode == 'ratio') {
      seedRatio = double.tryParse(_seedValue.text.trim()) ?? 1.0;
      if (seedRatio < 0) seedRatio = 0;
    } else if (_seedMode == 'time') {
      seedTime = int.tryParse(_seedValue.text.trim()) ?? 60;
      if (seedTime < 0) seedTime = 0;
    }

    final metaTimeout = int.tryParse(_metaTimeout.text.trim()) ?? 120;
    final trackers = _trackers.text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final env = await state.updateConfig({
      'downloadDir': dir,
      'downloadRateLimit': (dlKb < 0 ? 0 : dlKb) * 1024,
      'uploadRateLimit': (ulKb < 0 ? 0 : ulKb) * 1024,
      'seedRatioLimit': seedRatio,
      'seedTimeLimitMin': seedTime,
      'enableDht': _dht,
      'enableUpnp': _upnp,
      'proxyUrl': _proxyUrl.text.trim(),
      'metaTimeoutSec': metaTimeout,
      'clipboardWatch': _clipboard,
      'theme': _theme,
      'language': _language,
      'trackers': trackers,
    });
    if (!mounted) return;
    if (!env.ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(env.message ?? 'save failed')),
      );
    }
  }

  Future<void> _browseFolder() async {
    try {
      final picked = await getDirectoryPath(
        initialDirectory: _downloadDir.text.trim().isNotEmpty ? _downloadDir.text.trim() : null,
      );
      if (picked != null && picked.isNotEmpty && mounted) {
        setState(() => _downloadDir.text = picked);
        _scheduleSave(immediate: true);
      }
    } catch (_) {}
  }

  Future<void> _openFolder() async {
    final path = _downloadDir.text.trim().isNotEmpty ? _downloadDir.text.trim() : state.config.downloadDir;
    await openFolderOrShowDialog(context, state, path);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppConfig>(
      valueListenable: state.configNotifier,
      builder: (context, _, _) {
        final c = AppColors.of(context);
        final lang = state.lang;
        return Scaffold(
          backgroundColor: c.bg,
          appBar: AppBar(
            backgroundColor: c.panel,
            surfaceTintColor: Colors.transparent,
            title: Text(L.t(lang, 'settings'), style: TextStyle(fontWeight: FontWeight.w700, color: c.text)),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(
                  child: Text(L.t(lang, 'instantSave'), style: TextStyle(fontSize: 12, color: c.faint)),
                ),
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: c.line),
            ),
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                children: [
                  _sectionHeader(c, L.t(lang, 'infoSavePath')),
                  _panel(c, [
                    _settingBlock(
                      c,
                      title: L.t(lang, 'downloadDir'),
                      subtitle: state.isAndroid
                          ? L.t(lang, state.storageGranted ? 'storageGranted' : 'storageNotGranted')
                          : null,
                      subtitleColor: state.isAndroid && !state.storageGranted ? c.err : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 36,
                                  child: TextField(
                                    controller: _downloadDir,
                                    onChanged: (_) => _scheduleSave(),
                                    onSubmitted: (_) => _scheduleSave(immediate: true),
                                    style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: c.text),
                                    decoration: _compactInputDecoration(c),
                                  ),
                                ),
                              ),
                              if (!state.isAndroid) ...[
                                const SizedBox(width: 8),
                                FilledButton.tonal(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: c.panel2,
                                    foregroundColor: c.text,
                                    minimumSize: const Size(0, 36),
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                  ),
                                  onPressed: _browseFolder,
                                  child: Text(L.t(lang, 'change'), style: const TextStyle(fontSize: 12.5)),
                                ),
                              ],
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: L.t(lang, 'openFolder'),
                                icon: Icon(Icons.folder_open_rounded, size: 19, color: c.muted),
                                onPressed: _openFolder,
                              ),
                            ],
                          ),
                          if (state.isAndroid && !state.storageGranted) ...[
                            const SizedBox(height: 6),
                            TextButton(
                              onPressed: () => state.requestStorageAccess(),
                              child: Text(L.t(lang, 'storageGrant')),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ]),

                  _sectionHeader(c, L.t(lang, 'speedSection')),
                  _panel(c, [
                    _settingRow(
                      c,
                      title: L.t(lang, 'limitDownload'),
                      subtitle: L.t(lang, 'limitDownloadHint'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _unitField(c, _downloadLimit, 'KB/s', enabled: _dlLimited),
                          const SizedBox(width: 10),
                          Switch(
                            value: _dlLimited,
                            onChanged: (v) {
                              setState(() => _dlLimited = v);
                              _scheduleSave(immediate: true);
                            },
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: c.line),
                    _settingRow(
                      c,
                      title: L.t(lang, 'limitUpload'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _unitField(c, _uploadLimit, 'KB/s', enabled: _ulLimited),
                          const SizedBox(width: 10),
                          Switch(
                            value: _ulLimited,
                            onChanged: (v) {
                              setState(() => _ulLimited = v);
                              _scheduleSave(immediate: true);
                            },
                          ),
                        ],
                      ),
                    ),
                  ]),

                  _sectionHeader(c, L.t(lang, 'afterDownloadSection')),
                  _panel(c, [
                    _settingBlock(
                      c,
                      title: L.t(lang, 'seedPolicy'),
                      subtitle: L.t(lang, 'seedHint'),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _segmented(
                              c,
                              value: _seedMode,
                              options: [
                                ('stop', L.t(lang, 'seedStop')),
                                ('ratio', L.t(lang, 'seedByRatio')),
                                ('time', L.t(lang, 'seedByTime')),
                              ],
                              onChanged: (v) {
                                setState(() {
                                  _seedMode = v;
                                  if (v == 'ratio') _seedValue.text = '1.0';
                                  if (v == 'time') _seedValue.text = '60';
                                });
                                _scheduleSave(immediate: true);
                              },
                            ),
                            if (_seedMode != 'stop')
                              _unitField(
                                c,
                                _seedValue,
                                _seedMode == 'ratio' ? L.t(lang, 'unitRatio') : L.t(lang, 'unitMin'),
                                enabled: true,
                                allowDecimal: _seedMode == 'ratio',
                              ),
                          ],
                        ),
                      ),
                    ),
                  ]),

                  _sectionHeader(c, L.t(lang, 'general')),
                  _panel(c, [
                    _settingRow(
                      c,
                      title: L.t(lang, 'clipboardWatch'),
                      trailing: Switch(
                        value: _clipboard,
                        onChanged: (v) {
                          setState(() => _clipboard = v);
                          _scheduleSave(immediate: true);
                        },
                      ),
                    ),
                    Divider(height: 1, color: c.line),
                    _settingRow(
                      c,
                      title: L.t(lang, 'theme'),
                      trailing: _segmented(
                        c,
                        value: _theme,
                        options: [
                          ('system', L.t(lang, 'themeSystem')),
                          ('light', L.t(lang, 'themeLight')),
                          ('dark', L.t(lang, 'themeDark')),
                        ],
                        onChanged: (v) {
                          setState(() => _theme = v);
                          _scheduleSave(immediate: true);
                        },
                      ),
                    ),
                    Divider(height: 1, color: c.line),
                    _settingRow(
                      c,
                      title: L.t(lang, 'language'),
                      trailing: _segmented(
                        c,
                        value: _language,
                        options: const [
                          ('zh', '简体中文'),
                          ('en', 'English'),
                        ],
                        onChanged: (v) {
                          setState(() => _language = v);
                          _scheduleSave(immediate: true);
                        },
                      ),
                    ),
                  ]),

                  _sectionHeader(c, L.t(lang, 'network')),
                  _panel(c, [
                    _settingRow(
                      c,
                      title: L.t(lang, 'enableDht'),
                      trailing: Switch(
                        value: _dht,
                        onChanged: (v) {
                          setState(() => _dht = v);
                          _scheduleSave(immediate: true);
                        },
                      ),
                    ),
                    Divider(height: 1, color: c.line),
                    _settingRow(
                      c,
                      title: L.t(lang, 'enableUpnp'),
                      trailing: Switch(
                        value: _upnp,
                        onChanged: (v) {
                          setState(() => _upnp = v);
                          _scheduleSave(immediate: true);
                        },
                      ),
                    ),
                    Divider(height: 1, color: c.line),
                    _settingBlock(
                      c,
                      title: L.t(lang, 'proxyUrl'),
                      subtitle: L.t(lang, 'networkRestartHint'),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: SizedBox(
                          height: 36,
                          child: TextField(
                            controller: _proxyUrl,
                            onChanged: (_) => _scheduleSave(),
                            onSubmitted: (_) => _scheduleSave(immediate: true),
                            style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: c.text),
                            decoration: _compactInputDecoration(c, hint: L.t(lang, 'proxyHint')),
                          ),
                        ),
                      ),
                    ),
                    Divider(height: 1, color: c.line),
                    _settingRow(
                      c,
                      title: L.t(lang, 'metaTimeout'),
                      trailing: _unitField(c, _metaTimeout, 's', enabled: true),
                    ),
                    Divider(height: 1, color: c.line),
                    _settingBlock(
                      c,
                      title: L.t(lang, 'trackers'),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: TextField(
                          controller: _trackers,
                          maxLines: 4,
                          onChanged: (_) => _scheduleSave(),
                          style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: c.text),
                          decoration: _compactInputDecoration(
                            c,
                            hint: 'udp://tracker.opentrackr.org:1337/announce',
                          ),
                        ),
                      ),
                    ),
                  ]),

                  const SizedBox(height: 20),
                  Center(
                    child: Text(
                      'YukiDL v$appVersion ($appBuild) · ${L.t(lang, 'core')} ${state.coreVersion} · Go + anacrolix/torrent',
                      style: TextStyle(fontSize: 12, color: c.faint),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sectionHeader(AppColors c, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(
        title,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.accent, letterSpacing: 0.3),
      ),
    );
  }

  Widget _panel(AppColors c, List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  Widget _settingRow(
    AppColors c, {
    required String title,
    String? subtitle,
    required Widget trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: c.muted)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          trailing,
        ],
      ),
    );
  }

  Widget _settingBlock(
    AppColors c, {
    required String title,
    String? subtitle,
    Color? subtitleColor,
    required Widget child,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text)),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(fontSize: 12, color: subtitleColor ?? c.muted)),
          ],
          child,
        ],
      ),
    );
  }

  Widget _unitField(
    AppColors c,
    TextEditingController controller,
    String unit, {
    required bool enabled,
    bool allowDecimal = false,
  }) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.4,
      child: IgnorePointer(
        ignoring: !enabled,
        child: Container(
          height: 32,
          decoration: BoxDecoration(
            border: Border.all(color: c.line),
            borderRadius: BorderRadius.circular(8),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 72,
                child: TextField(
                  controller: controller,
                  textAlign: TextAlign.right,
                  keyboardType: TextInputType.numberWithOptions(decimal: allowDecimal),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(allowDecimal ? r'[0-9.]' : r'[0-9]')),
                  ],
                  onChanged: (_) => _scheduleSave(),
                  onSubmitted: (_) => _scheduleSave(immediate: true),
                  style: TextStyle(fontSize: 13, color: c.text, fontFeatures: const [FontFeature.tabularFigures()]),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  ),
                ),
              ),
              Container(
                color: c.panel2,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                alignment: Alignment.center,
                child: Text(unit, style: TextStyle(fontSize: 12, color: c.muted)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _segmented(
    AppColors c, {
    required String value,
    required List<(String, String)> options,
    required ValueChanged<String> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.panel2,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final opt in options)
            InkWell(
              borderRadius: BorderRadius.circular(7),
              onTap: () => onChanged(opt.$1),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: value == opt.$1 ? c.panel : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                  boxShadow: value == opt.$1
                      ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 3)]
                      : null,
                ),
                child: Text(
                  opt.$2,
                  style: TextStyle(
                    fontSize: 12.2,
                    fontWeight: value == opt.$1 ? FontWeight.w600 : FontWeight.w500,
                    color: value == opt.$1 ? c.text : c.muted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  InputDecoration _compactInputDecoration(AppColors c, {String? hint}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(fontSize: 12, color: c.faint),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      filled: true,
      fillColor: c.panel,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: c.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: c.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: c.accent)),
    );
  }
}
