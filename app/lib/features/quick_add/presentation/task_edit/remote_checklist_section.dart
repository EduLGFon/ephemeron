import 'package:drift/drift.dart' hide Column;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/core/ids/ids.dart';
import 'package:ephemeron/core/time/time.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/outbox_helper.dart';
import 'package:ephemeron/features/sync/application/sync_providers/sync_parity_strings.dart';

class RemoteChecklistSection extends ConsumerStatefulWidget {
  const RemoteChecklistSection({super.key, required this.taskId});

  final String taskId;

  @override
  ConsumerState<RemoteChecklistSection> createState() =>
      _RemoteChecklistSectionState();
}

class _RemoteChecklistSectionState
    extends ConsumerState<RemoteChecklistSection> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = SyncParityStrings.of(context);
    final db = ref.watch(appDatabaseProvider);
    return StreamBuilder<List<TaskChecklistItem>>(
      stream: db
          .select(db.taskChecklistItems)
          .watch()
          .map(
            (rows) =>
                rows.where((r) => r.taskId == widget.taskId).toList()
                  ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
          ),
      builder: (context, snapshot) {
        final items = snapshot.data ?? const <TaskChecklistItem>[];
        final done = items.where((i) => i.isChecked).length;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('${strings.syncParityChecklist} $done/${items.length}'),
              for (final item in items)
                CheckboxListTile(
                  key: ValueKey('remote-checklist-${item.id}'),
                  value: item.isChecked,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(item.displayName),
                  onChanged: (value) => _setChecked(item, value ?? false),
                  secondary: IconButton(
                    key: ValueKey('remove-checklist-${item.id}'),
                    icon: const Icon(Icons.close),
                    tooltip: MaterialLocalizations.of(context)
                        .deleteButtonTooltip,
                    onPressed: () => _remove(item.id),
                  ),
                ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _name,
                      decoration: InputDecoration(
                        labelText: strings.syncParityChecklistHint,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    key: const ValueKey('add-checklist-item'),
                    icon: const Icon(Icons.add),
                    iconSize: 32,
                    padding: const EdgeInsets.all(12),
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    tooltip: strings.syncParityAddChecklistItem,
                    onPressed: _add,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _enqueue() async {
    final db = ref.read(appDatabaseProvider);
    await enqueueOutbox(
      db,
      entity: 'task',
      entityId: widget.taskId,
      op: 'update',
    );
  }

  Future<void> _add() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final db = ref.read(appDatabaseProvider);
    final rows = await (db.select(
      db.taskChecklistItems,
    )..where((r) => r.taskId.equals(widget.taskId))).get();
    await db
        .into(db.taskChecklistItems)
        .insert(
          TaskChecklistItemsCompanion.insert(
            id: newId(),
            taskId: widget.taskId,
            displayName: Value(name),
            sortOrder: Value(rows.length),
            updatedAt: nowMs(),
          ),
        );
    _name.clear();
    await _enqueue();
  }

  Future<void> _setChecked(TaskChecklistItem item, bool checked) async {
    final db = ref.read(appDatabaseProvider);
    await (db.update(
      db.taskChecklistItems,
    )..where((r) => r.id.equals(item.id))).write(
      TaskChecklistItemsCompanion(
        isChecked: Value(checked),
        updatedAt: Value(nowMs()),
      ),
    );
    await _enqueue();
  }

  Future<void> _remove(String id) async {
    final db = ref.read(appDatabaseProvider);
    await (db.delete(
      db.taskChecklistItems,
    )..where((r) => r.id.equals(id))).go();
    await _enqueue();
  }
}
