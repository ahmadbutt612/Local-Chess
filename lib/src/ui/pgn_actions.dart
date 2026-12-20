import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library/game_record.dart';
import '../pgn.dart';
import '../platform.dart';
import 'theme.dart';

String gamePgn(GameRecord r) => recordToPgn(r);

void _snack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
}

/// Copy / save / share a PGN.
Future<void> showPgnExportSheet(
  BuildContext context,
  String Function() buildPgn, {
  String title = 'Export PGN',
  String? fileName,
}) {
  final pgn = buildPgn();
  final name = fileName ?? _fileNameFromPgn(pgn);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(title,
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textBright)),
          ),
          ListTile(
            leading: const Icon(Icons.copy),
            title: const Text('Copy PGN'),
            subtitle: const Text('Paste it into lichess, chess.com or any chess app'),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: pgn));
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) _snack(context, 'PGN copied');
            },
          ),
          ListTile(
            leading: const Icon(Icons.save_alt),
            title: const Text('Save as .pgn file'),
            onTap: () async {
              Navigator.pop(ctx);
              try {
                final ok = await NativeBridge.instance.saveTextFile(name, pgn);
                if (ok && context.mounted) _snack(context, 'Saved $name');
              } catch (e) {
                if (context.mounted) _snack(context, 'Could not save the file: $e');
              }
            },
          ),
          if (NativeBridge.instance.canShare)
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Share'),
              onTap: () {
                Navigator.pop(ctx);
                NativeBridge.instance
                    .share(pgn, subject: name.replaceAll('.pgn', ''), fileName: name);
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

String _fileNameFromPgn(String pgn) {
  final headers = <String, String>{};
  for (final m in RegExp(r'^\[(\w+)\s+"([^"]*)"\]', multiLine: true).allMatches(pgn)) {
    headers[m.group(1)!] = m.group(2)!;
  }
  return pgnFileName(headers);
}

/// Paste or open a PGN; returns the valid games in it, or null if cancelled.
Future<List<ImportedGame>?> showPgnImportDialog(BuildContext context) {
  return showDialog<List<ImportedGame>>(
    context: context,
    builder: (_) => const _ImportDialog(),
  );
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog();
  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final _text = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text;
    if (t == null || t.trim().isEmpty) {
      setState(() => _error = 'The clipboard is empty.');
      return;
    }
    setState(() {
      _text.text = t;
      _error = null;
    });
  }

  Future<void> _openFile() async {
    try {
      final t = await NativeBridge.instance.openTextFile();
      if (t == null) return;
      setState(() {
        _text.text = t;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = 'Could not open the file: $e');
    }
  }

  void _import() {
    setState(() => _busy = true);
    try {
      final skipped = <String>[];
      final games = importPgn(_text.text, skipped: skipped);
      if (skipped.isNotEmpty && games.length > 1) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('${skipped.length} game(s) skipped: ${skipped.first}')));
      }
      Navigator.pop(context, games);
    } on PgnImportException catch (e) {
      setState(() {
        _error = e.message;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Import PGN'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _paste,
                  icon: const Icon(Icons.content_paste, size: 18),
                  label: const Text('Paste'),
                ),
                OutlinedButton.icon(
                  onPressed: _openFile,
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('Open file'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _text,
              minLines: 6,
              maxLines: 10,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              decoration: const InputDecoration(
                hintText: '[Event "..."]\n\n1. e4 e5 2. Nf3 Nc6 ...',
                alignLabelWithHint: true,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.error_outline, color: AppColors.red, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_error!,
                        style: const TextStyle(color: AppColors.red)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy || _text.text.trim().isEmpty ? null : _import,
          child: const Text('Import'),
        ),
      ],
    );
  }
}

/// When a PGN holds several games: lets the player pick one.
Future<ImportedGame?> pickImportedGame(
    BuildContext context, List<ImportedGame> games) async {
  if (games.length == 1) return games.first;
  return showDialog<ImportedGame>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text('${games.length} games found'),
      children: [
        SizedBox(
          width: 480,
          height: 360,
          child: ListView.builder(
            itemCount: games.length,
            itemBuilder: (_, i) {
              final g = games[i];
              return ListTile(
                title: Text(g.title),
                subtitle: Text(
                    '${g.result}  •  ${g.moveCount} moves'
                    '${g.headers['Date'] != null ? '  •  ${g.headers['Date']}' : ''}'),
                onTap: () => Navigator.pop(ctx, g),
              );
            },
          ),
        ),
      ],
    ),
  );
}
