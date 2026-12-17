import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_info.dart';
import '../app_state.dart';
import '../l10n.dart';
import '../models.dart';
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
  late final TextEditingController _seedRatio;
  late final TextEditingController _seedTime;
  late final TextEditingController _proxyUrl;
  late final TextEditingController _metaTimeout;
  late final TextEditingController _trackers;
  late bool _dht;
  late bool _upnp;
  late bool _clipboard;
  late String _theme;
  late String _language;
  bool _saving = false;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    final c = state.config;
    _downloadDir = TextEditingController(text: c.downloadDir);
    _downloadLimit = TextEditingController(text: (c.downloadRateLimit ~/ 1024).toString());
    _uploadLimit = TextEditingController(text: (c.uploadRateLimit ~/ 1024).toString());
    _seedRatio = TextEditingController(text: c.seedRatioLimit.toString());
    _seedTime = TextEditingController(text: c.seedTimeLimitMin.toString());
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
    _downloadDir.dispose();
    _downloadLimit.dispose();
    _uploadLimit.dispose();
    _seedRatio.dispose();
    _seedTime.dispose();
    _proxyUrl.dispose();
    _metaTimeout.dispose();
    _trackers.dispose();
    super.dispose();
  }

  Future<void> _browseFolder() async {
    try {
      final picked = await getDirectoryPath(
        initialDirectory: _downloadDir.text.trim().isNotEmpty ? _downloadDir.text.trim() : null,
      );
      if (picked != null && picked.isNotEmpty && mounted) {
        setState(() => _downloadDir.text = picked);
      }
    } catch (_) {}
  }

  Future<void> _openFolder() async {
    final path = _downloadDir.text.trim().isNotEmpty ? _downloadDir.text.trim() : state.config.downloadDir;
    await openFolderOrShowDialog(context, state, path);
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final lang = state.lang;
    final dir = _downloadDir.text.trim();
    if (dir.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(L.t(lang, 'downloadDirRequired'))));
      return;
    }
    setState(() => _saving = true);
    final downloadKb = int.tryParse(_downloadLimit.text.trim()) ?? 0;
    final uploadKb = int.tryParse(_uploadLimit.text.trim()) ?? 0;
    final ratio = double.tryParse(_seedRatio.text.trim()) ?? 0;
    final seedMin = int.tryParse(_seedTime.text.trim()) ?? 0;
    final metaTimeout = int.tryParse(_metaTimeout.text.trim()) ?? 120;
    final proxyUrl = _proxyUrl.text.trim();
    final trackers = _trackers.text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final env = await state.updateConfig({
      'downloadDir': dir,
      'downloadRateLimit': (downloadKb < 0 ? 0 : downloadKb) * 1024,
      'uploadRateLimit': (uploadKb < 0 ? 0 : uploadKb) * 1024,
      'seedRatioLimit': ratio < 0 ? 0 : ratio,
      'seedTimeLimitMin': seedMin < 0 ? 0 : seedMin,
      'enableDht': _dht,
      'enableUpnp': _upnp,
      'proxyUrl': proxyUrl,
      'metaTimeoutSec': metaTimeout,
      'clipboardWatch': _clipboard,
      'theme': _theme,
      'language': _language,
      'trackers': trackers,
    });
    if (!mounted) return;
    setState(() => _saving = false);
    messenger.showSnackBar(SnackBar(
      content: Text(env.ok ? L.t(lang, 'saved') : (env.message ?? 'save failed')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppConfig>(
      valueListenable: state.configNotifier,
      builder: (context, _, _) {
        final lang = state.lang;
        final theme = Theme.of(context);
        return Scaffold(
          appBar: AppBar(
            title: Text(L.t(lang, 'settings')),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.check_rounded, size: 18),
                  label: Text(L.t(lang, 'save')),
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              _section(theme, L.t(lang, 'general')),
              _card([
                TextField(
                  controller: _downloadDir,
                  decoration: InputDecoration(
                    labelText: L.t(lang, 'downloadDir'),
                    prefixIcon: const Icon(Icons.folder_outlined, size: 20),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!state.isAndroid)
                          IconButton(
                            tooltip: L.t(lang, 'browseFolder'),
                            icon: const Icon(Icons.create_new_folder_outlined, size: 20),
                            onPressed: _browseFolder,
                          ),
                        IconButton(
                          tooltip: L.t(lang, 'openFolder'),
                          icon: const Icon(Icons.folder_open_rounded, size: 20),
                          onPressed: _openFolder,
                        ),
                      ],
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (state.isAndroid) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          L.t(lang, state.storageGranted ? 'storageGranted' : 'storageNotGranted'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: state.storageGranted ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.error,
                          ),
                        ),
                      ),
                      if (!state.storageGranted)
                        TextButton(
                          onPressed: () => state.requestStorageAccess(),
                          child: Text(L.t(lang, 'storageGrant')),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(L.t(lang, 'clipboardWatch')),
                  value: _clipboard,
                  onChanged: (v) => setState(() => _clipboard = v),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(L.t(lang, 'theme')),
                  trailing: DropdownButton<String>(
                    value: _theme,
                    underline: const SizedBox.shrink(),
                    items: [
                      DropdownMenuItem(value: 'system', child: Text(L.t(lang, 'themeSystem'))),
                      DropdownMenuItem(value: 'light', child: Text(L.t(lang, 'themeLight'))),
                      DropdownMenuItem(value: 'dark', child: Text(L.t(lang, 'themeDark'))),
                    ],
                    onChanged: (v) => setState(() => _theme = v ?? 'system'),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(L.t(lang, 'language')),
                  trailing: DropdownButton<String>(
                    value: _language,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 'zh', child: Text('简体中文')),
                      DropdownMenuItem(value: 'en', child: Text('English')),
                    ],
                    onChanged: (v) => setState(() => _language = v ?? 'zh'),
                  ),
                ),
              ]),
              _section(theme, L.t(lang, 'downloading')),
              _card([
                _numberField(_downloadLimit, L.t(lang, 'downloadLimit')),
                const SizedBox(height: 12),
                _numberField(_uploadLimit, L.t(lang, 'uploadLimit')),
              ]),
              _section(theme, L.t(lang, 'seeding')),
              _card([
                _numberField(_seedRatio, L.t(lang, 'seedRatio'), allowDecimal: true),
                const SizedBox(height: 12),
                _numberField(_seedTime, L.t(lang, 'seedTime')),
                const SizedBox(height: 8),
                Text(
                  L.t(lang, 'seedHint'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ]),
              _section(theme, L.t(lang, 'network')),
              _card([
                _tipBox(theme, L.t(lang, 'vpnTip')),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(L.t(lang, 'enableDht')),
                  value: _dht,
                  onChanged: (v) => setState(() => _dht = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(L.t(lang, 'enableUpnp')),
                  value: _upnp,
                  onChanged: (v) => setState(() => _upnp = v),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _proxyUrl,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: InputDecoration(
                    labelText: L.t(lang, 'proxyUrl'),
                    hintText: L.t(lang, 'proxyHint'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                _numberField(_metaTimeout, L.t(lang, 'metaTimeout')),
                const SizedBox(height: 8),
                Text(
                  L.t(lang, 'networkRestartHint'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _trackers,
                  maxLines: 4,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  decoration: InputDecoration(
                    labelText: L.t(lang, 'trackers'),
                    border: const OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
              ]),
              const SizedBox(height: 16),
              Center(
                child: Text(
                  'YukiDL v$appVersion ($appBuild) · ${L.t(lang, 'core')} ${state.coreVersion} · Go + anacrolix/torrent',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _section(ThemeData theme, String title) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(
          title,
          style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
        ),
      );

  Widget _card(List<Widget> children) => Card(
        margin: EdgeInsets.zero,
        child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)),
      );

  Widget _tipBox(ThemeData theme, String text) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.vpn_lock_rounded, size: 18, color: theme.colorScheme.onSecondaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSecondaryContainer),
              ),
            ),
          ],
        ),
      );

  Widget _numberField(TextEditingController c, String label, {bool allowDecimal = false}) => TextField(
        controller: c,
        keyboardType: TextInputType.numberWithOptions(decimal: allowDecimal),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(allowDecimal ? r'[0-9.]' : r'[0-9]')),
        ],
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      );
}
