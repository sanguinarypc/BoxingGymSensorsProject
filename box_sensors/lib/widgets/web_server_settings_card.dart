import 'package:material_ui/material_ui.dart';
import 'package:gap/gap.dart';
import 'package:box_sensors/widgets/custom_text_form_field.dart';
import 'package:box_sensors/services/dashboard_key.dart';
import 'package:box_sensors/services/database_helper.dart';

class WebServerSettingsCard extends StatefulWidget {
  final ThemeData theme;
  final TextEditingController webServerUrlController;
  final bool isLoading;
  final VoidCallback onSave;
  final DatabaseHelper dbHelper;

  const WebServerSettingsCard({
    super.key,
    required this.theme,
    required this.webServerUrlController,
    required this.isLoading,
    required this.onSave,
    required this.dbHelper,
  });

  @override
  State<WebServerSettingsCard> createState() => _WebServerSettingsCardState();
}

class _WebServerSettingsCardState extends State<WebServerSettingsCard> {
  List<Map<String, dynamic>> _servers = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadServers();
  }

  Future<void> _loadServers() async {
    try {
      final servers = await widget.dbHelper.fetchWebServers();
      if (mounted) setState(() => _servers = servers);
    } catch (e) {
      debugPrint('Error loading saved servers: $e');
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// The saved server whose URL is the one in the field, if any.
  Map<String, dynamic>? _selected(String url) {
    for (final s in _servers) {
      if (s['url'] == url.trim()) return s;
    }
    return null;
  }

  /// Makes the chosen server the dashboard used by the app (saved at once).
  Future<void> _select(Map<String, dynamic> server) async {
    setState(() => _busy = true);
    try {
      final url = server['url'] as String;
      final ok = await widget.dbHelper.updateWebServerUrl(url);
      if (!mounted) return;
      if (ok) widget.webServerUrlController.text = url;
      _showSnackBar(
        ok ? 'Dashboard server: ${server['name']}' : 'Failed to change server.',
      );
    } catch (e) {
      debugPrint('Error selecting server: $e');
      _showSnackBar('Failed to change server.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addOrEdit(Map<String, dynamic>? server) async {
    final oldUrl = server?['url'] as String?;
    final oldKey = oldUrl == null ? '' : await DashboardKey.load(oldUrl);
    if (!mounted) return;
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _WebServerDialog(
        title: server == null ? 'Add Server' : 'Edit Server',
        name: server?['name'] as String? ?? '',
        url:
            server?['url'] as String? ??
            widget.webServerUrlController.text.trim(),
        dashboardKey: oldKey,
        otherUrls: {
          for (final s in _servers)
            if (s['id'] != server?['id']) s['url'] as String,
        },
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final saved = await widget.dbHelper.saveWebServer(
        id: server?['id'] as int?,
        name: result['name']!,
        url: result['url']!,
      );
      if (!saved) {
        _showSnackBar('This URL is already in the list.');
        return;
      }
      final url = result['url']!;
      final key = result['key']!;
      if (oldUrl != null && oldUrl != url) await DashboardKey.save(oldUrl, '');
      await DashboardKey.save(url, key);
      // Editing the server in use: the app follows the new URL.
      if (server != null && server['url'] != result['url']) {
        final settings = await widget.dbHelper.fetchSettings();
        if (settings?['webServerUrl'] == server['url']) {
          await widget.dbHelper.updateWebServerUrl(result['url']!);
          if (mounted) widget.webServerUrlController.text = result['url']!;
        }
      }
      await _loadServers();
      if (key.isEmpty) {
        _showSnackBar(server == null ? 'Server added.' : 'Server updated.');
        return;
      }
      _showSnackBar(switch (await DashboardKey.check(url, key)) {
        DashboardKeyCheck.correct => 'Dashboard key is correct.',
        DashboardKeyCheck.wrong => 'Wrong dashboard key.',
        DashboardKeyCheck.notNeeded =>
          'Key saved. This server does not ask for a key.',
        DashboardKeyCheck.noAnswer =>
          'Key saved, but the server did not answer.',
      });
    } catch (e) {
      debugPrint('Error saving server: $e');
      _showSnackBar('Failed to save server.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> server) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Delete Server?'),
        content: Text(
          'Remove "${server['name']}" from the list? The address in use does not change.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('No'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Yes'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.dbHelper.deleteWebServer(server['id'] as int);
      // The address in use does not change, so its key stays too.
      final settings = await widget.dbHelper.fetchSettings();
      if (settings?['webServerUrl'] != server['url']) {
        await DashboardKey.save(server['url'] as String, '');
      }
      await _loadServers();
      _showSnackBar('Server removed from the list.');
    } catch (e) {
      debugPrint('Error deleting server: $e');
      _showSnackBar('Failed to delete server.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final disabled = widget.isLoading || _busy;
    return Card(
      color: theme.cardColor,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.outline, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Dashboard Web Server',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const Gap(16),
            // The list follows the URL field, also when it is typed by hand.
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.webServerUrlController,
              builder: (context, value, _) {
                final selected = _selected(value.text);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InputDecorator(
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        filled: true,
                        fillColor: theme.colorScheme.surface,
                        labelText: 'Saved servers',
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 4,
                          horizontal: 10,
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          value: selected?['id'] as int?,
                          isExpanded: true,
                          isDense: true,
                          hint: const Text(
                            'Custom URL (not in the list)',
                            style: TextStyle(fontSize: 14),
                          ),
                          items: [
                            for (final s in _servers)
                              DropdownMenuItem<int>(
                                value: s['id'] as int,
                                child: Text(
                                  s['name'] as String,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14),
                                ),
                              ),
                          ],
                          onChanged: disabled
                              ? null
                              : (id) {
                                  final server = _servers.firstWhere(
                                    (s) => s['id'] == id,
                                  );
                                  if (server != selected) _select(server);
                                },
                        ),
                      ),
                    ),
                    const Gap(4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        TextButton.icon(
                          onPressed: disabled ? null : () => _addOrEdit(null),
                          icon: const Icon(Icons.add),
                          label: const Text('Add'),
                        ),
                        TextButton.icon(
                          onPressed: disabled || selected == null
                              ? null
                              : () => _addOrEdit(selected),
                          icon: const Icon(Icons.edit),
                          label: const Text('Edit'),
                        ),
                        TextButton.icon(
                          onPressed: disabled || selected == null
                              ? null
                              : () => _delete(selected),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Delete'),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
            const Gap(8),
            CustomTextFormField(
              controller: widget.webServerUrlController,
              label: 'Dashboard Web Server URL',
              keyboardType: TextInputType.url,
              autocorrect: false,
            ),
            const Gap(16), // Consistent spacing
            ElevatedButton(
              onPressed: widget.isLoading ? null : widget.onSave,
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: theme.colorScheme.onPrimary,
                elevation: 6,
                shadowColor: theme.shadowColor,
                surfaceTintColor: theme.colorScheme.primaryContainer,
                fixedSize: const Size.fromHeight(40),
              ),
              child: const Text(
                'Save Web Server Setting',
                style: TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Name + URL + key form for a saved server. Owns its controllers, so they are
/// disposed only after the dialog has fully closed.
class _WebServerDialog extends StatefulWidget {
  final String title;
  final String name;
  final String url;
  final String dashboardKey;
  final Set<String> otherUrls; // URLs of the other saved servers

  const _WebServerDialog({
    required this.title,
    required this.name,
    required this.url,
    required this.dashboardKey,
    required this.otherUrls,
  });

  @override
  State<_WebServerDialog> createState() => _WebServerDialogState();
}

class _WebServerDialogState extends State<_WebServerDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name = TextEditingController(
    text: widget.name,
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.url,
  );
  late final TextEditingController _key = TextEditingController(
    text: widget.dashboardKey,
  );
  bool _showKey = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  String? _validateUrl(String? value) {
    final url = value?.trim() ?? '';
    final uri = Uri.tryParse(url);
    final ok =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!ok) return 'Start with http:// or https://';
    if (widget.otherUrls.contains(url)) return 'This URL is already in the list';
    return null;
  }

  /// The key travels in an HTTP header: Latin letters, digits and symbols only.
  String? _validateKey(String? value) =>
      RegExp(r'^[!-~]*$').hasMatch(value?.trim() ?? '')
      ? null
      : 'Only Latin letters, digits and symbols, no spaces';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true, // Room for the fields above the keyboard.
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomTextFormField(
              controller: _name,
              label: 'Name',
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
            ),
            const Gap(16),
            CustomTextFormField(
              controller: _url,
              label: 'URL',
              keyboardType: TextInputType.url,
              autocorrect: false,
              validator: _validateUrl,
            ),
            const Gap(16),
            CustomTextFormField(
              controller: _key,
              label: 'Dashboard key (if you have one)',
              keyboardType: TextInputType.visiblePassword,
              autocorrect: false,
              obscureText: !_showKey,
              suffixIcon: _showKey ? Icons.visibility_off : Icons.visibility,
              suffixIconTooltip: _showKey ? 'Hide key' : 'Show key',
              onSuffixIconPressed: () => setState(() => _showKey = !_showKey),
              validator: _validateKey,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.pop(context, {
              'name': _name.text.trim(),
              'url': _url.text.trim(),
              'key': _key.text.trim(),
            });
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
