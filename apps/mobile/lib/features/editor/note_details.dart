part of '../editor.dart';

extension _EditorDetails on _EditorScreenState {
  Future<void> _openDetails([_Details focus = _Details.title]) {
    final l = AppLocalizations.of(context)!;
    var saving = false;
    var saveFailed = false;
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => StatefulBuilder(
          builder: (context, setSheet) {
            Future<void> save() async {
              if (saving) return;
              setSheet(() => saving = true);
              await _save();
              if (mounted && _dirty && !_failed) await _save();
              if (!context.mounted ||
                  ModalRoute.of(context)?.isCurrent != true) {
                return;
              }
              if (mounted && !_failed && !_dirty) {
                Navigator.of(context).pop();
              } else {
                setSheet(() {
                  saving = false;
                  saveFailed = true;
                });
              }
            }

            return Scaffold(
              appBar: AppBar(
                title: Text(l.openDetails),
                actions: [
                  TextButton(
                    onPressed: saving ? null : save,
                    child: Text(l.templateSave),
                  ),
                ],
              ),
              body: SafeArea(
                child: ValueListenableBuilder<bool>(
                  valueListenable: _readOnlyChanges,
                  builder: (_, readOnly, _) => ListView(
                    padding: const EdgeInsets.all(OwnSpace.phoneInset),
                    children: [
                      if (saveFailed)
                        OwnBanner(
                          tone: OwnTone.error,
                          icon: Icons.error_outline,
                          message: l.saveFailedTitle,
                        ),
                      TextField(
                        controller: _title,
                        readOnly: readOnly || saving,
                        autofocus: focus == _Details.title && !readOnly,
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => _changed(),
                        decoration: InputDecoration(
                          labelText: l.title,
                          prefixIcon: const Icon(Icons.title),
                        ),
                      ),
                      const SizedBox(height: OwnSpace.l),
                      TextField(
                        controller: _category,
                        readOnly: readOnly || saving,
                        autofocus: focus == _Details.category && !readOnly,
                        onChanged: (_) => _changed(),
                        decoration: InputDecoration(
                          labelText: l.category,
                          prefixIcon: const Icon(Icons.folder_outlined),
                        ),
                      ),
                      const SizedBox(height: OwnSpace.s),
                      SwitchListTile(
                        secondary: Icon(
                          _favorite ? Icons.star : Icons.star_border,
                        ),
                        title: Text(l.favorite),
                        value: _favorite,
                        onChanged: saving
                            ? null
                            : (value) {
                                setSheet(() => _favorite = value);
                                _changed();
                              },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
