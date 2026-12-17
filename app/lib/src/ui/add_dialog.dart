import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../l10n.dart';
import 'torrent_picker.dart';

Future<bool?> showAddMagnetDialog(BuildContext context, AppState state, {String? prefill}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => _AddMagnetDialog(state: state, prefill: prefill),
  );
}

class _AddMagnetDialog extends StatefulWidget {
  const _AddMagnetDialog({required this.state, this.prefill});

  final AppState state;
  final String? prefill;

  @override
  State<_AddMagnetDialog> createState() => _AddMagnetDialogState();
}

class _AddMagnetDialogState extends State<_AddMagnetDialog> {
  late final TextEditingController _controller;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.prefill ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.isNotEmpty) {
      setState(() {
        _controller.text = text.trim();
        _error = null;
      });
    }
  }

  Future<void> _submit() async {
    final lang = widget.state.lang;
    final raw = _controller.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = L.t(lang, 'errorEmpty'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final env = await widget.state.addMagnet(raw);
    if (!mounted) return;
    if (!env.ok) {
      setState(() {
        _busy = false;
        _error = L.error(lang, env.code, env.message);
      });
      return;
    }
    Navigator.of(context).pop(true);
    messenger.showSnackBar(SnackBar(content: Text(L.t(lang, 'added'))));
  }

  Future<void> _pickTorrent() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await pickAndAddTorrent(context, widget.state);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.state.lang;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(L.t(lang, 'addMagnet')),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              maxLines: 4,
              minLines: 3,
              enabled: !_busy,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              decoration: InputDecoration(
                hintText: 'magnet:?xt=urn:btih:...',
                border: const OutlineInputBorder(),
                errorText: _error,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    L.t(lang, 'addHint'),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _pickTorrent,
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: Text(L.t(lang, 'pickTorrent')),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: _busy ? null : _paste,
          icon: const Icon(Icons.content_paste_rounded, size: 18),
          label: Text(L.t(lang, 'paste')),
        ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(L.t(lang, 'cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(L.t(lang, 'add')),
        ),
      ],
    );
  }
}
