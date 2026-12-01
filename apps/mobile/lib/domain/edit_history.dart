/// Undo/redo stacks of whole states (the editor keeps draft manifests,
/// which are immutable, so a snapshot is just a reference).
class EditHistory<T> {
  EditHistory({this.limit = 100});

  /// Oldest undo steps are dropped past this many.
  final int limit;

  final List<T> _undo = [];
  final List<T> _redo = [];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Call before changing the state, with the state being left.
  void record(T before) {
    _undo.add(before);
    if (_undo.length > limit) _undo.removeAt(0);
    _redo.clear();
  }

  /// Returns the state to go back to, or null; [current] becomes redoable.
  T? undo(T current) {
    if (_undo.isEmpty) return null;
    _redo.add(current);
    return _undo.removeLast();
  }

  /// Returns the state to go forward to, or null; [current] becomes undoable.
  T? redo(T current) {
    if (_redo.isEmpty) return null;
    _undo.add(current);
    return _redo.removeLast();
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}
