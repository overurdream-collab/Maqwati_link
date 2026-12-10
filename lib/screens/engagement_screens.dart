import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import '../widgets/maqwati_navigation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import '../services/fin08_api_client.dart';

String _error(Object e) =>
    e is Fin08ApiError ? e.message : 'تعذر إتمام الطلب. حاول التحديث.';
String _status(dynamic value) =>
    const {
      'new': 'جديد',
      'reviewing': 'قيد المراجعة',
      'in_progress': 'قيد التنفيذ',
      'done': 'تم التنفيذ',
      'rejected': 'مرفوض',
      'closed': 'مغلق',
      'completed': 'مكتمل',
      'anonymous_issued': 'تذكرة مجهولة محفوظة',
      'draft': 'مسودة',
      'available': 'متاح'
    }[value] ??
    '$value';
Map<String, dynamic> _map(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : {};

class EngagementHubScreen extends StatefulWidget {
  const EngagementHubScreen({super.key, required this.gateway});
  final Fin08HttpClaimsGateway gateway;
  @override
  State<EngagementHubScreen> createState() => _EngagementHubScreenState();
}

class _EngagementHubScreenState extends State<EngagementHubScreen> {
  final List<dynamic> _surveys = [], _tickets = [];
  Map<String, dynamic> _settings = {};
  String? _failure;
  bool _busy = true, _moreSurveys = false, _moreTickets = false;
  int _surveyOffset = 0, _ticketOffset = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final settings = await widget.gateway.sendEngagement('GET', 'settings');
      final tickets = await widget.gateway.sendEngagement('GET', 'tickets');
      final surveys = settings['enabled'] == true
          ? await widget.gateway.sendEngagement('GET', 'surveys')
          : <String, dynamic>{};
      if (mounted)
        setState(() {
          _settings = settings;
          _tickets
            ..clear()
            ..addAll(tickets['items'] as List? ?? []);
          _surveys
            ..clear()
            ..addAll(surveys['items'] as List? ?? []);
          _surveyOffset = 0;
          _ticketOffset = 0;
          _moreSurveys = surveys['has_more'] == true;
          _moreTickets = tickets['has_more'] == true;
        });
    } catch (e) {
      if (mounted) setState(() => _failure = _error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _more(bool survey) async {
    try {
      final offset = (survey ? _surveyOffset : _ticketOffset) + 20;
      final data = await widget.gateway.sendEngagement(
          'GET', survey ? 'surveys' : 'tickets',
          offset: offset);
      if (mounted)
        setState(() {
          if (survey) {
            _surveyOffset = offset;
            _surveys.addAll(data['items'] as List? ?? []);
            _moreSurveys = data['has_more'] == true;
          } else {
            _ticketOffset = offset;
            _tickets.addAll(data['items'] as List? ?? []);
            _moreTickets = data['has_more'] == true;
          }
        });
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_error(e))));
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(title: const Text('شاركنا رأيك'), actions: [
        IconButton(
            onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh))
      ]),
      body: _busy
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                if (_failure != null)
                  Text(_failure!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                if (_settings['enabled'] != true)
                  const Text(
                      'استقبال المشاركات الجديدة غير مفعّل حاليًا. تبقى مشاركاتك السابقة متاحة.'),
                if (_settings['enabled'] == true)
                  FilledButton.icon(
                      onPressed: () => _open(FeedbackComposeScreen(
                          gateway: widget.gateway,
                          attachments:
                              _settings['attachments_enabled'] == true)),
                      icon: const Icon(Icons.add_comment_outlined),
                      label: const Text('اقتراح أو شكوى أو ملاحظة')),
                const SizedBox(height: 20),
                Text('الاستبيانات',
                    style: Theme.of(context).textTheme.titleLarge),
                if (_surveys.isEmpty)
                  const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('لا توجد استبيانات متاحة حاليًا.')),
                for (final raw in _surveys)
                  Card(
                      child: ListTile(
                          title: Text('${raw['title']}'),
                          subtitle: Text(
                              '${_status(raw['progress'])} • ${raw['anonymous'] == true ? 'مجهول الهوية' : 'مرتبط بحسابك'}'),
                          trailing: const Icon(Icons.chevron_left),
                          onTap: () => _open(SurveyParticipationScreen(
                              gateway: widget.gateway,
                              surveyId: raw['id'] as String)))),
                if (_moreSurveys)
                  TextButton(
                      onPressed: () => _more(true),
                      child: const Text('المزيد من الاستبيانات')),
                const SizedBox(height: 20),
                Text('مشاركاتي', style: Theme.of(context).textTheme.titleLarge),
                if (_tickets.isEmpty) const Text('لم ترسل مشاركة بعد.'),
                for (final raw in _tickets)
                  Card(
                      child: ListTile(
                          title: Text('${raw['title']}'),
                          subtitle: Text(_status(raw['status'])),
                          onTap: () => _open(FeedbackThreadScreen(
                              gateway: widget.gateway,
                              ticketId: raw['id'] as String)))),
                if (_moreTickets)
                  TextButton(
                      onPressed: () => _more(false),
                      child: const Text('المزيد من المشاركات')),
              ])));
}

class SurveyParticipationScreen extends StatefulWidget {
  const SurveyParticipationScreen(
      {super.key,
      required this.gateway,
      required this.surveyId,
      this.storage = const FlutterSecureStorage()});
  final Fin08HttpClaimsGateway gateway;
  final String surveyId;
  final FlutterSecureStorage storage;
  @override
  State<SurveyParticipationScreen> createState() =>
      _SurveyParticipationScreenState();
}

class _SurveyParticipationScreenState extends State<SurveyParticipationScreen> {
  Map<String, dynamic>? _survey;
  Map<String, dynamic> _answers = {}, _cap = {};
  String? _failure, _notice;
  bool _busy = true;
  int? _version;
  int _draftVersion = 0;
  final _form = GlobalKey<FormState>();
  String get _key => 'survey-private-${_survey!['privacy_scope']}';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _persist() async {
    try {
      await widget.storage
          .write(key: _key, value: jsonEncode({..._cap, 'answers': _answers}));
    } catch (_) {
      throw const Fin08ApiError(
          'تعذر حفظ تذكرة الخصوصية بأمان على هذا الجهاز. لم يتم الإرسال.');
    }
  }

  Future<void> _load() async {
    try {
      final data = await widget.gateway
          .sendEngagement('GET', 'surveys/${widget.surveyId}');
      _survey = data;
      _answers =
          _map(data['response']?['answers'] ?? data['draft']?['answers']);
      _version = data['response']?['version'] as int?;
      _draftVersion = data['draft']?['version'] as int? ?? 0;
      if (data['anonymous'] == true) {
        String? saved;
        try {
          saved = await widget.storage.read(key: _key);
        } catch (_) {
          throw const Fin08ApiError(
              'تعذر فتح تذكرة الخصوصية المحفوظة على الجهاز.');
        }
        if (saved != null) {
          _cap = _map(jsonDecode(saved));
          _answers = _map(_cap['answers'] ?? _answers);
          if (_cap['signature'] != null) {
            final result = await widget.gateway.sendEngagement(
                'POST', 'surveys/${widget.surveyId}/response-access',
                body: _capability);
            if (result['response'] != null) {
              _version = result['response']['version'] as int;
              _answers = _map(result['response']['answers']);
            }
          }
        }
        if (data['issued'] == true && _cap['token'] == null)
          _notice =
              'سبق إصدار تذكرة مجهولة لحسابك. افتح هذا الاستبيان من الجهاز الذي بدأت منه؛ لا يمكن استعادة إجابة مجهولة من جهاز آخر.';
      }
    } catch (e) {
      _failure = _error(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, dynamic> get _capability =>
      {'token': _cap['token'], 'signature': _cap['signature']};
  bool get _editable =>
      _survey?['eligible'] == true &&
      (_version == null || _survey?['allow_edit'] == true) &&
      !(_survey?['issued'] == true && _cap['token'] == null);
  Future<void> _submit({bool draft = false}) async {
    if (!draft && !(_form.currentState?.validate() ?? false)) return;
    setState(() => _busy = true);
    try {
      final id = widget.surveyId;
      if (draft) {
        if (_cap['token'] != null) {
          await _persist();
        } else {
          final saved = await widget.gateway.sendEngagement(
              'POST', 'surveys/$id/draft',
              body: {'answers': _answers, 'version': _draftVersion});
          _draftVersion = saved['version'] as int;
        }
        _notice = 'حُفظت المسودة.';
      } else {
        if (_survey!['anonymous'] == true) {
          if (_cap['token'] == null) {
            final random = Random.secure();
            _cap = {
              'token':
                  base64UrlEncode(List.generate(32, (_) => random.nextInt(256)))
                      .replaceAll('=', '')
            };
          }
          // Persist before issuing: retries must reuse exactly the same private token.
          await _persist();
          if (_cap['signature'] == null) {
            final grant = await widget.gateway.sendEngagement(
                'POST', 'surveys/$id/grant',
                body: {'token': _cap['token'], 'answers': _answers});
            _cap['signature'] = grant['signature'];
            await _persist();
          }
        }
        final result = await widget.gateway
            .sendEngagement('POST', 'surveys/$id/respond', body: {
          'answers': _answers,
          if (_version != null) 'version': _version,
          if (_survey!['anonymous'] == true) ..._capability
        });
        _version = result['version'] as int;
        _notice = 'تم إرسال إجابتك بنجاح.';
        if (_survey!['anonymous'] == true) {
          _cap['submitted_version'] = _version;
          try {
            await widget.storage.write(key: _key, value: jsonEncode(_cap));
          } catch (_) {
            /* Submission is already confirmed; never report it as unsent. */
          }
        }
      }
    } catch (e) {
      _notice = _error(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _question(Map<String, dynamic> q) {
    final id = q['id'] as String, type = q['type'];
    final required = q['required'] == true;
    final enabled = _editable && !_busy;
    Widget field;
    if (type == 'short_text' || type == 'long_text') {
      field = TextFormField(
          key: ValueKey('$id-$_version'),
          initialValue: _answers[id] as String? ?? '',
          enabled: enabled,
          minLines: 1,
          maxLines: type == 'long_text' ? 6 : 2,
          maxLength: type == 'long_text' ? 8000 : 500,
          onChanged: (v) => _answers[id] = v,
          validator: (v) =>
              required && (v ?? '').trim().isEmpty ? 'هذا السؤال مطلوب' : null);
    } else if (type == 'multiple') {
      final selected = List<String>.from(_answers[id] as List? ?? []);
      field = FormField<List<String>>(
          validator: (_) => required && (_answers[id] as List? ?? []).isEmpty
              ? 'اختر إجابة على الأقل'
              : null,
          builder: (state) => Column(children: [
                for (final o in q['options'] as List)
                  CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${o['label']}'),
                      value: selected.contains(o['id']),
                      onChanged: !enabled
                          ? null
                          : (checked) {
                              if (checked == true &&
                                  selected.length >=
                                      (q['max_choices'] as int)) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text(
                                            'بلغت الحد المسموح للاختيارات.')));
                                return;
                              }
                              setState(() {
                                checked == true
                                    ? selected.add(o['id'] as String)
                                    : selected.remove(o['id']);
                                _answers[id] = selected;
                              });
                              state.didChange(selected);
                            }),
                if (state.hasError)
                  Text(state.errorText!,
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error))
              ]));
    } else {
      final options = <DropdownMenuItem<Object>>[];
      if (type == 'single') {
        for (final o in q['options'] as List)
          options.add(DropdownMenuItem(
              value: o['id'] as String, child: Text('${o['label']}')));
      } else if (type == 'yes_no') {
        options.addAll(const [
          DropdownMenuItem(value: true, child: Text('نعم')),
          DropdownMenuItem(value: false, child: Text('لا'))
        ]);
      } else {
        for (int n = q['min_value'] as int; n <= (q['max_value'] as int); n++)
          options.add(DropdownMenuItem(value: n, child: Text('$n')));
      }
      field = DropdownButtonFormField<Object>(
          key: ValueKey('$id-$_version'),
          initialValue: _answers[id],
          items: options,
          isExpanded: true,
          onChanged: !enabled ? null : (v) => setState(() => _answers[id] = v),
          validator: (v) => required && v == null ? 'اختر إجابة' : null,
          decoration: const InputDecoration(hintText: 'اختر إجابتك'));
    }
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${q['position']}. ${q['label']}${required ? ' *' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  field
                ])));
  }

  @override
  Widget build(BuildContext context) {
    final survey = _survey;
    return Scaffold(
        appBar: MaqwatiAppBar(title: Text(survey?['title'] as String? ?? 'الاستبيان')),
        body: survey == null
            ? Center(
                child: _busy
                    ? const CircularProgressIndicator()
                    : Text(_failure ?? 'تعذر التحميل'))
            : Form(
                key: _form,
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  Text('${survey['description']}'),
                  if (survey['image_base64'] != null)
                    Image.memory(base64Decode(survey['image_base64'] as String),
                        height: 180),
                  const SizedBox(height: 12),
                  Text(survey['anonymous'] == true
                      ? 'إجابة مجهولة: لا تُحفظ هويتك مع الإجابات المرسلة. المسودة قبل الإرسال خاصة بحسابك. احتفظ بهذا الجهاز للوصول إلى إجابتك وتعديلها إذا سُمح بذلك.'
                      : 'هذه الإجابة مرتبطة بحسابك ويمكن للمسؤول المخوّل الاطلاع عليها.'),
                  if (_version != null) const Text('إجابتك محفوظة.'),
                  if (_failure != null) Text(_failure!),
                  if (_notice != null)
                    Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_notice!, key: const Key('survey_notice'))),
                  for (final q in survey['questions'] as List)
                    _question(_map(q)),
                  if (_editable) ...[
                    OutlinedButton(
                        onPressed: _busy ? null : () => _submit(draft: true),
                        child: const Text('حفظ مسودة')),
                    FilledButton(
                        onPressed: _busy ? null : () => _submit(),
                        child: Text(_version == null
                            ? 'إرسال الإجابات'
                            : 'حفظ تعديل الإجابة'))
                  ],
                  if (_busy) const LinearProgressIndicator()
                ])));
  }
}

class FeedbackComposeScreen extends StatefulWidget {
  const FeedbackComposeScreen(
      {super.key, required this.gateway, required this.attachments});
  final Fin08HttpClaimsGateway gateway;
  final bool attachments;
  @override
  State<FeedbackComposeScreen> createState() => _FeedbackComposeScreenState();
}

class _FeedbackComposeScreenState extends State<FeedbackComposeScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController(),
      _description = TextEditingController(),
      _category = TextEditingController();
  String _kind = 'suggestion';
  bool _anonymous = false, _busy = false;
  String? _image, _failure, _imageMime;
  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _category.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 85);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 5000000)
        throw const Fin08ApiError('الصورة أكبر من 5 ميجابايت.');
      if (mounted)
        setState(() {
          _image = base64Encode(bytes);
          _imageMime = bytes.length > 2 && bytes[0] == 0xff
              ? 'image/jpeg'
              : bytes.length > 4 && bytes[0] == 0x89
                  ? 'image/png'
                  : 'image/webp';
        });
    } catch (e) {
      if (mounted) setState(() => _failure = _error(e));
    }
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      final row = await widget.gateway.sendEngagement('POST', 'tickets', body: {
        'kind': _kind,
        'anonymous': _anonymous,
        'title': _title.text.trim(),
        'description': _description.text.trim(),
        'category': _category.text.trim(),
        if (_image != null) 'attachment_base64': _image,
        if (_image != null) 'attachment_mime': _imageMime,
      });
      if (mounted)
        Navigator.pushReplacement(
            context,
            MaterialPageRoute<void>(
                builder: (_) => FeedbackThreadScreen(
                    gateway: widget.gateway, ticketId: row['id'] as String)));
    } catch (e) {
      if (mounted) setState(() => _failure = _error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(title: const Text('مشاركة جديدة')),
      body: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            DropdownButtonFormField<String>(
                initialValue: _kind,
                items: const [
                  DropdownMenuItem(value: 'suggestion', child: Text('اقتراح')),
                  DropdownMenuItem(value: 'complaint', child: Text('شكوى')),
                  DropdownMenuItem(value: 'note', child: Text('ملاحظة'))
                ],
                onChanged: _busy ? null : (v) => setState(() => _kind = v!)),
            TextFormField(
                controller: _title,
                maxLength: 160,
                decoration: const InputDecoration(labelText: 'العنوان'),
                validator: (v) =>
                    (v ?? '').trim().length < 2 ? 'أدخل عنوانًا واضحًا' : null),
            TextFormField(
                controller: _category,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'التصنيف'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'أدخل تصنيفًا' : null),
            TextFormField(
                controller: _description,
                maxLength: 8000,
                minLines: 4,
                maxLines: 10,
                decoration: const InputDecoration(labelText: 'التفاصيل'),
                validator: (v) => (v ?? '').trim().length < 3
                    ? 'اكتب تفاصيل المشاركة'
                    : null),
            SwitchListTile(
                title: const Text('إخفاء هويتي عن فريق المعالجة'),
                subtitle: const Text('تظل قادرًا على متابعة الردود من حسابك.'),
                value: _anonymous,
                onChanged:
                    _busy ? null : (v) => setState(() => _anonymous = v)),
            if (widget.attachments)
              OutlinedButton.icon(
                  onPressed: _busy ? null : _pick,
                  icon: const Icon(Icons.image_outlined),
                  label: Text(
                      _image == null ? 'إرفاق صورة' : 'تغيير الصورة المرفقة')),
            if (_image != null)
              Image.memory(base64Decode(_image!), height: 160),
            if (_failure != null) Text(_failure!),
            FilledButton(
                onPressed: _busy ? null : _send,
                child: const Text('إرسال المشاركة')),
            if (_busy) const LinearProgressIndicator()
          ])));
}

class FeedbackThreadScreen extends StatefulWidget {
  const FeedbackThreadScreen(
      {super.key, required this.gateway, required this.ticketId});
  final Fin08HttpClaimsGateway gateway;
  final String ticketId;
  @override
  State<FeedbackThreadScreen> createState() => _FeedbackThreadScreenState();
}

class _FeedbackThreadScreenState extends State<FeedbackThreadScreen> {
  Map<String, dynamic>? _ticket;
  String? _failure;
  bool _busy = true;
  final _reply = TextEditingController();
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await widget.gateway
          .sendEngagement('GET', 'tickets/${widget.ticketId}');
      if (mounted) setState(() => _ticket = data);
    } catch (e) {
      if (mounted) setState(() => _failure = _error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    if (_reply.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.gateway.sendEngagement(
          'POST', 'tickets/${widget.ticketId}/reply', body: {
        'message': _reply.text.trim(),
        'version': _ticket!['version']
      });
      _reply.clear();
      await _load();
    } catch (e) {
      if (mounted)
        setState(() {
          _failure = _error(e);
          _busy = false;
        });
    }
  }

  Future<void> _image(String id) async {
    try {
      final data =
          await widget.gateway.sendEngagement('GET', 'attachments/$id');
      if (mounted)
        await showDialog<void>(
            context: context,
            builder: (_) => Dialog(
                child: InteractiveViewer(
                    child: Image.memory(
                        base64Decode(data['data_base64'] as String)))));
    } catch (e) {
      if (mounted) setState(() => _failure = _error(e));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: MaqwatiAppBar(title: const Text('متابعة المشاركة'), actions: [
        IconButton(
            onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh))
      ]),
      body: _ticket == null
          ? Center(
              child: _busy
                  ? const CircularProgressIndicator()
                  : Text(_failure ?? 'تعذر التحميل'))
          : ListView(padding: const EdgeInsets.all(16), children: [
              Text('${_ticket!['title']}',
                  style: Theme.of(context).textTheme.titleLarge),
              Text('الحالة: ${_status(_ticket!['status'])}'),
              SelectableText('${_ticket!['description']}'),
              for (final a in _ticket!['attachments'] as List)
                TextButton.icon(
                    onPressed: () => _image(a['id'] as String),
                    icon: const Icon(Icons.image_outlined),
                    label: const Text('عرض المرفق')),
              for (final m in _ticket!['messages'] as List)
                Card(
                    child: ListTile(
                        title: Text(m['author_type'] == 'admin'
                            ? 'رد الإدارة'
                            : 'توضيحك'),
                        subtitle: SelectableText('${m['body']}'))),
              if (!['closed', 'rejected'].contains(_ticket!['status'])) ...[
                TextField(
                    controller: _reply,
                    maxLength: 4000,
                    minLines: 2,
                    maxLines: 6,
                    decoration:
                        const InputDecoration(labelText: 'إضافة توضيح أو رد')),
                FilledButton(
                    onPressed: _busy ? null : _send,
                    child: const Text('إرسال التوضيح'))
              ],
              if (_failure != null) Text(_failure!),
              if (_busy) const LinearProgressIndicator()
            ]));
}
