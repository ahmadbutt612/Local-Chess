import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';

import '../library/game_record.dart';
import '../library/game_store.dart';
import '../pgn.dart';
import 'analysis_screen.dart';
import 'pgn_actions.dart';
import 'theme.dart';
import 'widgets.dart';

/// "My games": every game played on this device, plus imported ones.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final _store = GameStore.instance;
  final Set<String> _selected = {};

  bool get _selecting => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _store.load();
  }

  void _open(GameRecord r) {
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => AnalysisScreen.forRecord(r)));
  }

  void _toggle(GameRecord r) => setState(() {
        if (!_selected.remove(r.id)) _selected.add(r.id);
      });

  Future<bool> _confirmDelete(int n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(n == 1 ? 'Delete this game?' : 'Delete $n games?'),
        content: const Text('Deleted games cannot be recovered.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteSelected() async {
    if (!await _confirmDelete(_selected.length)) return;
    await _store.delete(_selected);
    setState(_selected.clear);
  }

  Future<void> _deleteOne(GameRecord r) async {
    if (!await _confirmDelete(1)) return;
    await _store.delete([r.id]);
  }

  Future<void> _deleteAll() async {
    final all = _store.games;
    if (all.isEmpty || !await _confirmDelete(all.length)) return;
    await _store.delete(all.map((g) => g.id));
    setState(_selected.clear);
  }

  void _exportSelected() {
    final games = _store.games.where((g) => _selected.contains(g.id)).toList();
    _exportGames(games);
  }

  void _exportGames(List<GameRecord> games) {
    if (games.isEmpty) return;
    showPgnExportSheet(
      context,
      () => games.reversed.map(recordToPgn).join('\n\n'),
      title: games.length == 1 ? 'Export game' : 'Export ${games.length} games',
      fileName: games.length == 1 ? null : 'local_chess_games.pgn',
    );
  }

  Future<void> _import() async {
    final games = await showPgnImportDialog(context);
    if (games == null || !mounted) return;
    if (games.length == 1) {
      Navigator.push(context,
          MaterialPageRoute(builder: (_) => AnalysisScreen.imported(games.first)));
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${games.length} games found'),
        content: const Text('Save them all to My games, or open one?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'open'), child: const Text('Open one')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Save all')),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'open') {
      final g = await pickImportedGame(context, games);
      if (g != null && mounted) {
        Navigator.push(context,
            MaterialPageRoute(builder: (_) => AnalysisScreen.imported(g)));
      }
      return;
    }
    for (final g in games) {
      await _store.save(recordFromTree(g.tree, id: GameStore.newId()));
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved ${games.length} games')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selected.clear);
      },
      child: Scaffold(
        appBar: _selecting
            ? AppBar(
                leading: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(_selected.clear),
                ),
                title: Text('${_selected.length} selected'),
                actions: [
                  IconButton(
                    tooltip: 'Select all',
                    icon: const Icon(Icons.select_all),
                    onPressed: () => setState(
                        () => _selected.addAll(_store.games.map((g) => g.id))),
                  ),
                  IconButton(
                    tooltip: 'Export PGN',
                    icon: const Icon(Icons.description_outlined),
                    onPressed: _exportSelected,
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _deleteSelected,
                  ),
                ],
              )
            : AppBar(
                title: const Text('My games'),
                actions: [
                  IconButton(
                    tooltip: 'Import PGN',
                    icon: const Icon(Icons.file_open_outlined),
                    onPressed: _import,
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'export') _exportGames(_store.games);
                      if (v == 'delete') _deleteAll();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'export', child: Text('Export all as PGN')),
                      PopupMenuItem(value: 'delete', child: Text('Delete all games')),
                    ],
                  ),
                ],
              ),
        body: ListenableBuilder(
          listenable: _store,
          builder: (context, _) {
            if (!_store.loaded) {
              return const Center(child: CircularProgressIndicator());
            }
            final games = _store.games;
            if (games.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.history, size: 56, color: AppColors.textDim),
                      const SizedBox(height: 12),
                      const Text('No games yet',
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textBright)),
                      const SizedBox(height: 6),
                      const Text(
                        'Games you play are saved here automatically.\nYou can also import games from a PGN.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.textDim),
                      ),
                      const SizedBox(height: 18),
                      OutlinedButton.icon(
                        onPressed: _import,
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Import PGN'),
                      ),
                    ],
                  ),
                ),
              );
            }
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: games.length,
                  separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
                  itemBuilder: (context, i) {
                    final g = games[i];
                    final selected = _selected.contains(g.id);
                    return _GameTile(
                      game: g,
                      selected: selected,
                      onTap: () => _selecting ? _toggle(g) : _open(g),
                      onLongPress: () => _toggle(g),
                      onMenu: (action) {
                        switch (action) {
                          case 'analyze':
                            _open(g);
                          case 'export':
                            _exportGames([g]);
                          case 'delete':
                            _deleteOne(g);
                        }
                      },
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _GameTile extends StatelessWidget {
  const _GameTile({
    required this.game,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onMenu,
  });

  final GameRecord game;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final void Function(String) onMenu;

  @override
  Widget build(BuildContext context) {
    final g = game;
    final outcome = g.outcomeForMe;
    final (badge, color) = switch (outcome) {
      'win' => ('Won', AppColors.green),
      'loss' => ('Lost', AppColors.red),
      'draw' => ('Draw', AppColors.textDim),
      _ when !g.finished => ('Unfinished', AppColors.gold),
      _ => (g.result.replaceAll('1/2', '½'), AppColors.textDim),
    };
    final moves = (g.moves.length + 1) ~/ 2;
    final title = g.myColor != null ? 'vs ${g.opponentName}' : '${g.white} vs ${g.black}';
    final details = <String>[
      if (g.timeLabel.isNotEmpty) g.timeLabel,
      if (g.label != 'Standard') g.label,
      '$moves move${moves == 1 ? '' : 's'}',
      if (g.imported) 'Imported',
    ].join('  •  ');
    final d = g.date;
    final date =
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return Material(
      color: selected ? AppColors.surfaceHigh : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: selected
                    ? const CircleAvatar(
                        backgroundColor: AppColors.green,
                        child: Icon(Icons.check, color: Colors.white))
                    : Container(
                        decoration: BoxDecoration(
                          color: AppColors.surfaceHigh,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        padding: const EdgeInsets.all(4),
                        child: Image(
                            image: pieceImage(
                                g.myColor ?? dc.Side.white, dc.Role.king)),
                      ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(title,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textBright)),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: color.withAlpha(40),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(badge,
                              style: TextStyle(
                                  color: color,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(details,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
                    Text(
                      g.resultText == null ? date : '$date  •  ${g.resultText}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: onMenu,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'analyze', child: Text('Review & analyze')),
                  PopupMenuItem(value: 'export', child: Text('Export PGN')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
