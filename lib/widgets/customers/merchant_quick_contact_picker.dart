import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/fin08_api_client.dart';

/// Fetches only the authenticated contact directory. The finance book and its
/// summaries are deliberately not involved in choosing a contact.
class MerchantQuickContactPicker extends StatefulWidget {
  const MerchantQuickContactPicker({
    super.key,
    required this.gateway,
    required this.type,
  });

  final Fin08ClaimsGateway gateway;
  final MovementType type;

  @override
  State<MerchantQuickContactPicker> createState() =>
      _MerchantQuickContactPickerState();
}

class _MerchantQuickContactPickerState
    extends State<MerchantQuickContactPicker> {
  final _items = <String, Fin08MerchantContact>{};
  final _seenCursors = <String>{};
  Timer? _debounce;
  String _query = '';
  String? _next;
  String? _error;
  int _generation = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String text) {
    final nextQuery = text.trim();
    if (nextQuery == _query) return;
    _debounce?.cancel();
    setState(() {
      _query = nextQuery;
      _generation++;
      _items.clear();
      _seenCursors.clear();
      _next = null;
      _error = null;
      _loading = true;
    });
    _debounce = Timer(const Duration(milliseconds: 280), _load);
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_next == null || _loading)) return;
    final generation = ++_generation;
    final cursor = more ? _next : null;
    final query = _query;
    setState(() {
      _loading = true;
      _error = null;
      if (!more) {
        _next = null;
        _items.clear();
        _seenCursors.clear();
      }
    });
    try {
      final result = await widget.gateway.merchantContacts(
        cursor: cursor,
        limit: 50,
        search: query.isEmpty ? null : query,
      );
      if (!mounted || generation != _generation) return;
      final next = result.nextCursor;
      setState(() {
        _items.addEntries(
            result.items.map((contact) => MapEntry(contact.id, contact)));
        _next = next != null && _seenCursors.add(next) ? next : null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error is Fin08ApiError
            ? error.message
            : 'تعذر تحميل قائمة العملاء. جرّب مرة أخرى.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const Key('merchant_quick_contact_picker'),
        scrollable: true,
        title: Text(widget.type == MovementType.debt
            ? 'اختر العميل لتسجيل دين جديد'
            : 'اختر العميل لاستلام مبلغ'),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('quick_contact_search'),
                onChanged: _search,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  labelText: 'البحث بالاسم أو رقم الهاتف',
                ),
              ),
              const SizedBox(height: 8),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null) ...[
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
                TextButton(
                  onPressed: () => _load(more: _next != null),
                  child: const Text('إعادة المحاولة'),
                ),
              ],
              if (!_loading && _error == null && _items.isEmpty)
                Text(_query.isEmpty
                    ? 'لا يوجد عملاء في سجلك.'
                    : 'لا يوجد عميل مطابق للبحث.'),
              for (final contact in _items.values)
                ListTile(
                  key: ValueKey('quick_contact_${contact.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(contact.name),
                  subtitle:
                      Text(contact.phone, textDirection: TextDirection.ltr),
                  trailing: const Icon(Icons.chevron_left_rounded),
                  onTap: () => Navigator.pop(context, contact),
                ),
              if (_next != null && !_loading && _error == null)
                TextButton(
                  onPressed: () => _load(more: true),
                  child: const Text('المزيد من العملاء'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
        ],
      );
}
