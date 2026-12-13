/* Administrative browser client. Session cookies are HttpOnly; no credentials in browser storage. */
const $ = (selector) => document.querySelector(selector);
const state = {
  session: null,
  page: 'overview',
  q: '',
  filter: '',
  offset: 0,
  serial: 0,
};
const labels = {
  bookings: 'الحجوزات',
  storefront: 'واجهة المتجر',
  media_upload: 'محتوى الاستوديو',
};
const paths = {
  dashboard: 'M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h7v7h-7z',
  people:
    'M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2 M16 3a4 4 0 0 1 0 8 M22 21v-2a4 4 0 0 0-3-3.87 M13 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0z',
  store:
    'M3 9l2-6h14l2 6 M3 9v3a3 3 0 0 0 6 0 3 3 0 0 0 6 0 3 3 0 0 0 6 0V9H3z M5 15v6h14v-6 M10 21v-6h4v6',
  media:
    'M4 3h16a1 1 0 0 1 1 1v16a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M3 16l5-5 4 4 4-7 5 8 M8 7h.01',
  calendar:
    'M8 2v4 M16 2v4 M3 10h18 M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z M8 14h2 M14 14h2 M8 18h2',
  finance: 'M3 5h18v14H3z M3 9h18 M7 14h4 M16 14h1',
  plan: 'M12 2l9 5v10l-9 5-9-5V7l9-5z M3 7l9 5 9-5 M12 12v10',
  settings: 'M4 7h16 M4 17h16 M8 4v6 M16 14v6',
  audit: 'M6 3h12v18H6z M9 7h6 M9 11h6 M9 15h4',
};
const sections = {
  home_banners: [
    'إعلانات الرئيسية',
    'النشر على واجهات التطبيق',
    'غيّر الصور والوصف والترتيب وحدّد أين يظهر كل إعلان.',
    'media',
  ],
  surveys: [
    'الاستبيانات والآراء',
    'قياس الرضا',
    'أسئلة بإصدارات ثابتة وجمهور محدد ونتائج تحترم الخصوصية.',
    'audit',
  ],
  feedback: [
    'الاقتراحات والشكاوى',
    'خدمة المستخدمين',
    'متابعة المشاركات والردود والملاحظات الداخلية.',
    'people',
  ],
  engagement_settings: [
    'إعدادات المشاركة',
    'الخصوصية والاستهداف',
    'تفعيل القسم والمرفقات والتنبيهات وفهرس الجمهور.',
    'settings',
  ],
  staff: [
    'إدارة الموظفين',
    'العضويات والأدوار',
    'متابعة الموظفين وقوالب الصلاحيات دون مشاركة بيانات دخول المالك.',
    'people',
  ],
  requests: [
    'طلبات الاشتراك',
    'مراجعة الإيداعات',
    'لا تفعيل قبل التحقق الفعلي من وصول الإيداع.',
    'finance',
  ],
  billing_settings: [
    'إعدادات الاشتراكات',
    'الحسابات والسياسات',
    'حسابات الاستلام وسياسة التجديد والترقية.',
    'settings',
  ],
  deposits: [
    'الإيداعات',
    'التحقق المالي',
    'إيداعات متحقق منها واستخدامها في الطلبات.',
    'finance',
  ],
  overview: [
    'نظرة عامة',
    'لوحة المتابعة',
    'صورة واضحة لأعمال المنصة، من مكان واحد.',
    'dashboard',
  ],
  merchants: [
    'التجار',
    'إدارة الحسابات',
    'متابعة حسابات التجار والجلسات والباقات.',
    'store',
  ],
  customers: [
    'العملاء',
    'إدارة الحسابات',
    'عرض حسابات العملاء وإدارة جلساتهم.',
    'people',
  ],
  stores: [
    'المتاجر',
    'حضور التجار',
    'مراجعة المتاجر والتحكم بظهورها في الدليل العام.',
    'store',
  ],
  studio: [
    'استوديو التجار',
    'الصور والفيديو',
    'راجع المحتوى المنشور، وأخفِ الوسائط أو أعد إظهارها.',
    'media',
  ],
  bookings: [
    'الحجوزات',
    'متابعة التشغيل',
    'متابعة الحجوزات الحالية دون تغيير موافقات الأطراف.',
    'calendar',
  ],
  movements: [
    'السجل المالي',
    'متابعة الحقوق',
    'قيود معتمدة للقراءة، مع فصل كامل بين العملات.',
    'finance',
  ],
  plans: [
    'الباقات',
    'إدارة الخدمات التجارية',
    'أنشئ الباقات وحدد أسعارها ومددها وخدماتها.',
    'plan',
  ],
  subscriptions: [
    'الاشتراكات',
    'باقات التجار',
    'تابع مدد الاشتراك وحالته ونسخة الباقة المعتمدة.',
    'calendar',
  ],
  services: [
    'التحكم بالخدمات',
    'التفعيل والإيقاف',
    'تحكم بالخدمات التجارية مع حفظ سبب كل قرار.',
    'settings',
  ],
  operational_incidents: [
    'بلاغات الأعطال',
    'المراقبة التشغيلية',
    'أحدث البلاغات المجمّعة من التطبيق والخدمات، دون بيانات الحسابات.',
    'audit',
  ],
  audit: [
    'سجل التدقيق',
    'الشفافية والمتابعة',
    'سجل القرارات الإدارية وأحداث المنصة.',
    'audit',
  ],
};
const statusNames = {
  active: 'نشط',
  paused: 'موقوف مؤقتًا',
  cancelled: 'ملغي',
  expired: 'منتهي',
  awaiting_confirmation: 'بانتظار التأكيد',
  confirmed: 'مؤكد',
  preparing: 'قيد التجهيز',
  ready: 'جاهز',
  collected: 'تم الاستلام',
  debt: 'دين',
  payment: 'دفعة',
  merchant: 'تاجر',
  customer: 'عميل',
};

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined && text !== null) node.textContent = String(text);
  return node;
}
function icon(name) {
  const node = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  node.setAttribute('viewBox', '0 0 24 24');
  node.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(node.namespaceURI, 'path');
  path.setAttribute('d', paths[name] || paths.dashboard);
  node.append(path);
  return node;
}
function button(text, callback, cls = 'secondary small-button') {
  const node = el('button', cls, text);
  node.type = 'button';
  node.addEventListener('click', callback);
  return node;
}
function tag(text, color = 'gray') {
  return el('span', 'pill ' + color, text);
}
const count = (value) => new Intl.NumberFormat('ar').format(value ?? 0);
const date = (value) =>
  value
    ? new Intl.DateTimeFormat('ar', { dateStyle: 'medium' }).format(
        new Date(value),
      )
    : '—';
function money(value) {
  const [integer, fraction] = String(value ?? '0').split('.');
  const formatted = integer.replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  const tail = fraction?.replace(/0+$/, '');
  return formatted + (tail ? '.' + tail : '');
}
function toast(message) {
  $('#toast').textContent = message;
  $('#toast').hidden = false;
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => {
    $('#toast').hidden = true;
  }, 4500);
}
function loginScreen(message = '') {
  state.session = null;
  state.serial++;
  $('#workspace').hidden = true;
  $('#login').hidden = false;
  $('#login-error').textContent = message;
  $('#login-form').elements.password.value = '';
  $('#content').replaceChildren();
  $('#toast').hidden = true;
  $('#modal').close();
}
async function api(path, data) {
  const response = await fetch('/admin/api/' + path, {
    method: data === undefined ? 'GET' : 'POST',
    credentials: 'same-origin',
    headers: {
      accept: 'application/json',
      ...(data === undefined
        ? {}
        : {
            'content-type': 'application/json',
            ...(state.session ? { 'x-admin-csrf': state.session.csrf } : {}),
          }),
    },
    ...(data === undefined ? {} : { body: JSON.stringify(data) }),
    signal: AbortSignal.timeout(20000),
  });
  const result = await response.json();
  if (!response.ok) {
    if (response.status === 401 && path !== 'login')
      loginScreen('انتهت الجلسة. سجّل الدخول مجددًا.');
    throw new Error(result.message || 'تعذر تنفيذ الطلب.');
  }
  return result;
}
function field(label, name, value = '', options = {}) {
  const holder = el('label', '', label);
  const input = el(options.tag || 'input');
  input.name = name;
  if (options.items) {
    for (const [key, title] of options.items) {
      const item = el('option', '', title);
      item.value = key;
      input.append(item);
    }
  }
  if (input.tagName === 'INPUT') input.type = options.type || 'text';
  input.value = value;
  input.required = options.required !== false;
  if (options.max) input.maxLength = options.max;
  if (options.dir) input.dir = options.dir;
  if (options.type === 'number') {
    input.min = options.min ?? 1;
    input.max = options.numberMax ?? 3660;
  }
  holder.append(input);
  return holder;
}
function check(label, name, checked) {
  const holder = el('label', 'check');
  const input = el('input');
  input.type = 'checkbox';
  input.name = name;
  input.checked = checked;
  holder.append(input, document.createTextNode(label));
  return holder;
}
function dialog(title, nodes, save, submitText = 'حفظ التغييرات') {
  $('#modal-title').textContent = title;
  $('#modal-body').replaceChildren(...nodes);
  $('#modal-error').textContent = '';
  $('#modal-submit').textContent = submitText;
  $('#modal-submit').hidden = !save;
  $('#modal-form').onsubmit = async (event) => {
    event.preventDefault();
    if (!save) return;
    const submit = $('#modal-submit');
    submit.disabled = true;
    $('#modal-close').disabled = true;
    $('#modal-cancel').disabled = true;
    $('#modal-error').textContent = '';
    try {
      await save(new FormData($('#modal-form')));
      $('#modal').close();
      toast('تم حفظ التغيير وتسجيله في سجل التدقيق.');
      await render();
    } catch (failure) {
      $('#modal-error').textContent = failure.message || 'تعذر حفظ التغيير.';
    } finally {
      submit.disabled = false;
      $('#modal-close').disabled = false;
      $('#modal-cancel').disabled = false;
    }
  };
  $('#modal').showModal();
}
function confirmAction(title, note, path, payload) {
  dialog(
    title,
    [
      el('p', 'modal-note', note),
      field('سبب القرار', 'reason', '', { tag: 'textarea', max: 500 }),
    ],
    (form) => api(path, { ...payload, reason: form.get('reason') }),
    'تأكيد القرار',
  );
}
function empty(
  title = 'لا توجد نتائج بعد',
  description = 'ستظهر السجلات هنا عند توفرها.',
) {
  const node = el('div', 'empty');
  node.append(el('strong', '', title), el('p', '', description));
  return node;
}
function table(headers, items, row) {
  if (!items.length)
    return empty('لا توجد سجلات مطابقة', 'جرّب تعديل البحث أو أضف أول سجل.');
  const wrap = el('div', 'table-wrap'),
    node = el('table'),
    head = el('thead'),
    hr = el('tr'),
    body = el('tbody');
  for (const title of headers) {
    const cell = el('th', '', title);
    cell.scope = 'col';
    hr.append(cell);
  }
  head.append(hr);
  for (const item of items) {
    const tr = el('tr');
    for (const value of row(item)) {
      const td = el('td');
      if (value instanceof Node) td.append(value);
      else td.textContent = String(value ?? '—');
      tr.append(td);
    }
    body.append(tr);
  }
  node.append(head, body);
  wrap.append(node);
  return wrap;
}
function nameCell(title, subtitle) {
  const n = el('div');
  n.append(
    el('strong', '', title || 'حساب بدون اسم'),
    el('small', 'cell-sub', subtitle),
  );
  return n;
}
function actions(...nodes) {
  const n = el('div', 'row-actions');
  n.append(...nodes);
  return n;
}
function pagination(data) {
  const node = el('div', 'pagination');
  node.append(
    el(
      'span',
      '',
      `عرض ${count(data.items.length)} من ${count(data.total)} سجل`,
    ),
  );
  const buttons = el('div');
  const previous = button('السابق', () => {
    state.offset = Math.max(0, state.offset - data.limit);
    render();
  });
  previous.disabled = state.offset === 0;
  const next = button('التالي', () => {
    state.offset += data.limit;
    render();
  });
  next.disabled = !data.has_more;
  buttons.append(previous, next);
  node.append(buttons);
  return node;
}
function searchToolbar(options) {
  const node = el('form', 'toolbar');
  const label = el('label', 'search-box'),
    input = el('input');
  input.name = 'q';
  input.placeholder = 'ابحث بالاسم أو بيانات السجل…';
  input.value = state.q;
  input.maxLength = 100;
  input.setAttribute('aria-label', 'بحث في السجلات');
  label.append(el('span', '', '⌕'), input);
  node.append(label);
  if (options) {
    const select = el('select');
    select.setAttribute('aria-label', 'تصفية السجل');
    select.name = 'filter';
    for (const [value, text] of options) {
      const option = el('option', '', text);
      option.value = value;
      select.append(option);
    }
    select.value = state.filter || options[0][0];
    select.onchange = () => {
      state.filter = select.value;
      state.offset = 0;
      render();
    };
    node.append(select);
  }
  const submit = el('button', 'secondary', 'بحث');
  submit.type = 'submit';
  node.append(submit);
  node.onsubmit = (event) => {
    event.preventDefault();
    state.q = input.value;
    state.offset = 0;
    render();
  };
  return node;
}
function query(extra = {}) {
  return new URLSearchParams({
    q: state.q,
    offset: String(state.offset),
    ...extra,
  }).toString();
}

function operationsCenter(data) {
  const panel = el('section', 'panel ops-center');
  panel.setAttribute('aria-labelledby', 'ops-center-heading');
  const title = el('h2', '', 'مركز المتابعة');
  title.id = 'ops-center-heading';
  panel.append(title, el('p', 'ops-intro', 'ما يحتاج إلى انتباه اليوم، من سجلات النظام الحالية.'));
  const grid = el('div', 'ops-grid');
  const time = new Intl.DateTimeFormat('ar', {
    dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Aden',
  });
  for (const [key, label, scope, destination, action] of [
    ['incidents', 'أعطال تشغيلية', 'بلاغات خطأ مجمّعة خلال آخر 24 ساعة', 'operational_incidents', 'راجع بلاغات الأعطال'],
    ['requests', 'طلبات اشتراك تحتاج قرارًا', 'جديدة أو قيد المراجعة أو التحقق', 'requests', 'راجع طلبات الاشتراك'],
    ['complaints', 'شكاوى مفتوحة', 'جديدة أو قيد المراجعة أو المعالجة', 'feedback', 'راجع الشكاوى'],
  ]) {
    const row = data?.[key];
    const card = el('article', 'ops-card');
    card.dataset.opsMetric = key;
    const value = el('strong', 'ops-value', row?.available ? count(row.count) : 'غير متاح');
    value.dataset.opsValue = row?.available ? String(row.count) : 'unavailable';
    card.append(el('h3', '', label), value, el('p', 'ops-scope', scope));
    if (row?.available && row.oldest_at) {
      card.append(el('small', 'ops-age', (key === 'incidents' ? 'أقدم ظهور في الفترة: ' : 'الأقدم منذ: ')
        + time.format(new Date(row.oldest_at))));
      if (key === 'complaints') card.append(el('small', 'ops-age',
        row.assignee ? 'متابع الشكوى الأقدم: ' + row.assignee : 'الشكوى الأقدم غير مسندة'));
    }
    card.append(button(action, () => navigate(destination), 'quiet-button ops-action'));
    grid.append(card);
  }
  panel.append(grid);
  return panel;
}

async function overview() {
  const [data, services, stores, operations] = await Promise.all([
    api('overview'),
    api('services'),
    api('stores?offset=0'),
    api('operations-center').catch(() => null),
  ]);
  const root = el('div'),
    stats = el('div', 'stats-grid');
  for (const [title, value, glyph, color, hint] of [
    ['إجمالي التجار', data.merchants, 'store', 'purple', 'حسابات تجارية مسجلة'],
    ['إجمالي العملاء', data.customers, 'people', 'blue', 'حسابات هوية موثقة'],
    [
      'حجوزات قيد المتابعة',
      data.open_bookings,
      'calendar',
      'green',
      'باستثناء المستلمة والملغاة',
    ],
    [
      'اشتراكات نشطة',
      data.subscriptions,
      'plan',
      'amber',
      `${count(data.plans)} باقات مفعلة`,
    ],
  ]) {
    const card = el('article', 'stat-card ' + color),
      top = el('div', 'stat-top'),
      badge = el('span', 'stat-icon');
    badge.append(icon(glyph));
    top.append(el('span', 'stat-label', title), badge);
    card.append(
      top,
      el('div', 'stat-value', count(value)),
      el('p', 'stat-foot', hint),
    );
    stats.append(card);
  }
  root.append(operationsCenter(operations), stats);
  const columns = el('div', 'dashboard-grid'),
    chartPanel = el('article', 'panel'),
    head = el('div', 'panel-head'),
    chartCopy = el('div');
  chartCopy.append(
    el('h2', '', 'نشاط العمليات المعتمدة'),
    el('p', '', 'عدد القيود اليومية خلال آخر ١٤ يومًا'),
  );
  head.append(chartCopy, tag('آخر أسبوعين', 'purple'));
  chartPanel.append(head);
  const bars = el('div', 'chart');
  bars.setAttribute('role', 'img');
  bars.setAttribute('aria-label', 'عدد القيود اليومية المعتمدة لآخر أسبوعين');
  const max = Math.max(1, ...data.activity.map((d) => d.count));
  for (const day of data.activity) {
    const col = el('div', 'bar-col'),
      bar = el('div', 'bar');
    // Dynamic geometry is exposed through a stylesheet rule, never untrusted HTML.
    bar.setAttribute('data-level', String(Math.round((day.count / max) * 10)));
    col.title = `${date(day.day)}: ${count(day.count)} قيد`;
    col.append(bar);
    bars.append(col);
  }
  const chartLabels = el('div', 'chart-labels');
  chartLabels.append(
    el(
      'span',
      '',
      new Intl.DateTimeFormat('ar', { day: 'numeric', month: 'short' }).format(
        new Date(data.activity[0].day),
      ),
    ),
    el(
      'span',
      '',
      new Intl.DateTimeFormat('ar', { day: 'numeric', month: 'short' }).format(
        new Date(data.activity.at(-1).day),
      ),
    ),
  );
  const chartNote = el('div', 'chart-note');
  chartNote.append(
    el('span', 'legend-dot'),
    document.createTextNode('القيود المعتمدة فقط · دون جمع العملات'),
  );
  chartPanel.append(bars, chartLabels, chartNote);
  const servicePanel = el('article', 'panel'),
    serviceHead = el('div', 'panel-head'),
    serviceCopy = el('div');
  serviceCopy.append(
    el('h2', '', 'حالة الخدمات'),
    el('p', '', 'التحكم بالتشغيل من مكان واحد'),
  );
  serviceHead.append(
    serviceCopy,
    button('إدارة ←', () => navigate('services'), 'quiet-button'),
  );
  servicePanel.append(serviceHead);
  const list = el('div', 'service-summary');
  for (const item of services.items) {
    const line = el('div', 'service-line'),
      badge = el('span', 'stat-icon');
    badge.append(
      icon(
        item.id === 'bookings'
          ? 'calendar'
          : item.id === 'storefront'
            ? 'store'
            : 'media',
      ),
    );
    const copy = el('div', 'service-copy');
    copy.append(
      el('strong', '', labels[item.id]),
      el('small', '', 'آخر تغيير ' + date(item.updated_at)),
    );
    line.append(
      badge,
      copy,
      tag(item.enabled ? 'مفعلة' : 'متوقفة', item.enabled ? 'green' : 'red'),
    );
    list.append(line);
  }
  servicePanel.append(list);
  columns.append(chartPanel, servicePanel);
  root.append(columns);
  const finance = el('article', 'panel'),
    financeHead = el('div', 'panel-head'),
    financeCopy = el('div');
  financeCopy.append(
    el('h2', '', 'ملخص السجل المالي'),
    el('p', '', 'الأرصدة من القيود المعتمدة، وبشكل مستقل لكل عملة'),
  );
  financeHead.append(financeCopy, tag('للقراءة فقط', 'gray'));
  finance.append(financeHead);
  const currencyCards = el('div', 'currencies');
  for (const code of ['YER', 'SAR', 'USD']) {
    const item = data.currencies.find((c) => c.currency === code) || {
      debts: '0',
      payments: '0',
      balance: '0',
    };
    const card = el('div', 'currency-card'),
      title = el('div', 'currency-title');
    title.append(
      el(
        'h3',
        '',
        {
          YER: 'الريال اليمني',
          SAR: 'الريال السعودي',
          USD: 'الدولار الأمريكي',
        }[code],
      ),
      tag(code, 'purple'),
    );
    card.append(title, el('div', 'balance', money(item.balance)));
    for (const [label, amount] of [
      ['ديون معتمدة', item.debts],
      ['دفعات معتمدة', item.payments],
    ]) {
      const line = el('div', 'currency-detail');
      line.append(el('span', '', label), el('b', '', money(amount)));
      card.append(line);
    }
    currencyCards.append(card);
  }
  finance.append(currencyCards);
  root.append(finance);
  const latest = el('article', 'panel latest-panel'),
    latestHead = el('div', 'panel-head');
  latestHead.append(
    el('h2', '', 'أحدث المتاجر'),
    button('كل المتاجر ←', () => navigate('stores'), 'quiet-button'),
  );
  latest.append(
    latestHead,
    table(
      ['المتجر', 'الموقع', 'الحالة', 'آخر تحديث'],
      stores.items.slice(0, 4),
      (row) => [
        nameCell(row.store_name || row.verified_display_name, row.merchant_id),
        row.market || row.governorate || '—',
        tag(
          row.hidden ? 'مخفي من الدليل' : row.is_open ? 'مفتوح' : 'مغلق',
          row.hidden ? 'red' : row.is_open ? 'green' : 'gray',
        ),
        date(row.updated_at),
      ],
    ),
  );
  root.append(latest);
  return root;
}

async function accounts(role) {
  const data = await api('accounts?' + query({ role }));
  const root = el('div');
  root.append(searchToolbar());
  root.append(
    table(
      ['الحساب', 'رقم الجوال', 'الجلسات النشطة', 'تاريخ الانضمام', 'إجراءات'],
      data.items,
      (row) => [
        nameCell(
          row.display_name || (role === 'merchant' ? 'حساب تاجر' : 'حساب عميل'),
          row.subject,
        ),
        row.phone,
        tag(count(row.active_sessions), row.active_sessions ? 'green' : 'gray'),
        date(row.created_at),
        actions(
          ...(role === 'merchant'
            ? [button('طلبات الاشتراك', () => navigate('requests'))]
            : []),
          button(
            'إنهاء الجلسات',
            () =>
              confirmAction(
                'إنهاء جلسات الحساب',
                'سيُطلب من المستخدم تسجيل الدخول مجددًا. لن يُحذف الحساب أو تتغير أي بيانات مالية.',
                `accounts/${encodeURIComponent(row.subject)}/revoke-sessions`,
                {},
              ),
            'danger-button small-button',
          ),
        ),
      ],
    ),
    pagination(data),
  );
  return root;
}

async function stores() {
  const data = await api('stores?' + query());
  const root = el('div');
  root.append(searchToolbar());
  root.append(
    table(
      ['المتجر', 'الموقع', 'حالة المتجر', 'الدليل العام', 'إجراءات'],
      data.items,
      (row) => [
        nameCell(
          row.store_name || row.verified_display_name,
          row.verified_display_name,
        ),
        [row.governorate, row.market].filter(Boolean).join(' · ') || '—',
        tag(row.is_open ? 'مفتوح' : 'مغلق', row.is_open ? 'green' : 'gray'),
        tag(row.hidden ? 'مخفي' : 'ظاهر', row.hidden ? 'red' : 'green'),
        actions(
          button(
            row.hidden ? 'إظهار في الدليل' : 'إخفاء من الدليل',
            () =>
              confirmAction(
                'تغيير ظهور المتجر',
                'يتغير ظهوره في الدليل العام فقط، ولا تُحذف بياناته أو علاقاته أو حقوق العملاء.',
                `stores/${encodeURIComponent(row.merchant_id)}/visibility`,
                { hidden: !row.hidden },
              ),
            row.hidden
              ? 'secondary small-button'
              : 'danger-button small-button',
          ),
        ),
      ],
    ),
    pagination(data),
  );
  return root;
}
async function studio() {
  const data = await api('studio?' + query({ kind: state.filter || '' })),
    root = el('div');
  root.append(
    searchToolbar([
      ['', 'كل الوسائط'],
      ['image', 'الصور'],
      ['video', 'الفيديوهات'],
    ]),
  );
  if (!data.items.length)
    root.append(
      empty('الاستوديو فارغ', 'ستظهر صور وفيديوهات التجار المنشورة هنا.'),
    );
  const cards = el('div', 'studio-grid');
  for (const item of data.items) {
    const card = el('article', 'media-card'),
      preview = el('div', 'media-preview');
    const src = `/admin/api/studio/${encodeURIComponent(item.merchant_id)}/${encodeURIComponent(item.item_key)}/content`;
    const media = el(item.kind === 'video' ? 'video' : 'img');
    media.src = src;
    if (item.kind === 'video') {
      media.controls = true;
      media.preload = 'none';
    } else {
      media.alt = item.caption || item.store_name || 'وسيط متجر';
      media.loading = 'lazy';
    }
    media.addEventListener('error', () => {
      media.hidden = true;
      if (!preview.querySelector('.media-unavailable'))
        preview.append(
          el('span', 'media-unavailable muted', 'تعذر عرض الوسيط'),
        );
    });
    preview.append(
      media,
      tag(
        item.hidden
          ? 'مخفي عن العملاء'
          : item.kind === 'video'
            ? 'فيديو'
            : 'صورة',
        item.hidden ? 'red' : 'purple',
      ),
    );
    const info = el('div', 'media-info');
    info.append(
      el('h3', '', item.caption || 'وسيط بدون عنوان'),
      el(
        'p',
        '',
        `${item.store_name || 'متجر'} · ${((item.encoded_bytes * 3) / 4 / 1_000_000).toFixed(2)} MB تقريبًا`,
      ),
    );
    const download = el('a', '', 'فتح الوسيط ↗');
    download.href = src;
    download.target = '_blank';
    download.rel = 'noopener noreferrer';
    info.append(
      actions(
        button(
          item.hidden ? 'إعادة الإظهار' : 'إخفاء الوسيط',
          () =>
            confirmAction(
              'مراجعة محتوى الاستوديو',
              'يُحجب المحتوى عن واجهات العملاء دون حذفه من متجر التاجر أو تغيير العمليات المالية.',
              `studio/${encodeURIComponent(item.merchant_id)}/${encodeURIComponent(item.item_key)}/visibility`,
              { hidden: !item.hidden },
            ),
          item.hidden ? 'secondary small-button' : 'danger-button small-button',
        ),
        download,
      ),
    );
    card.append(preview, info);
    cards.append(card);
  }
  root.append(cards, pagination(data));
  return root;
}
async function genericList(kind) {
  const data = await api(kind + '?' + query()),
    root = el('div');
  root.append(searchToolbar());
  const headers =
    kind === 'bookings'
      ? ['العميل والمتجر', 'الصنف', 'العدد', 'الموعد', 'الحالة']
      : ['التاجر', 'نوع القيد', 'المبلغ', 'العملة', 'التاريخ', 'منفذ العملية'];
  root.append(
    table(headers, data.items, (row) =>
      kind === 'bookings'
        ? [
            nameCell(row.customer_name, row.verified_display_name),
            row.item,
            count(row.bundles),
            date(row.booking_day) + ' · ' + row.pickup_time,
            tag(
              statusNames[row.status] || row.status,
              row.status === 'collected'
                ? 'green'
                : row.status === 'cancelled'
                  ? 'gray'
                  : 'purple',
            ),
          ]
        : [
            nameCell(row.verified_display_name, row.id),
            tag(
              statusNames[row.type] || row.type,
              row.type === 'payment' ? 'green' : 'purple',
            ),
            money(row.amount),
            row.currency,
            date(row.posted_at),
            row.executor_name || row.executed_by || 'سجل سابق غير منسوب',
          ],
    ),
    pagination(data),
  );
  return root;
}
async function plans() {
  const data = await api('plans'),
    root = el('div');
  root.append(
    el(
      'div',
      'info-strip',
      'تعديل الباقة يطبق على التفعيلات الجديدة. الاشتراكات الحالية تحتفظ بنسخة إعداداتها وقت التفعيل.',
    ),
  );
  if (!data.items.length)
    root.append(
      empty(
        'ابدأ بإنشاء أول باقة',
        'حدد السعر والمدة والحدود، ثم راجع طلبات الاشتراك والإيداع قبل التفعيل.',
      ),
    );
  const cards = el('div', 'cards-grid');
  for (const item of data.items) {
    const card = el('article', 'panel plan-card'),
      head = el('div', 'panel-head');
    head.append(
      el('h2', '', item.name),
      tag(item.account_type === 'customer' ? 'عميل' : 'تاجر'),
      tag(
        item.enabled ? 'مفعلة' : 'غير مفعلة',
        item.enabled ? 'green' : 'gray',
      ),
    );
    const price = el('div', 'plan-price', money(item.price));
    price.append(el('small', '', item.currency));
    const features = el('div', 'plan-features');
    for (const service of item.services)
      features.append(el('span', '', labels[service] || service));
    if (!item.services.length)
      features.append(el('span', '', 'بدون خدمات تجارية مضافة'));
    card.append(
      head,
      price,
      el('p', 'muted', `مدة الباقة ${count(item.duration_days)} يوم`),
      features,
      actions(
        ...(permitted('catalog.write')
          ? [button('تعديل الباقة', () => planDialog(item))]
          : []),
        tag(`نسخة ${count(item.version)}`, 'gray'),
      ),
    );
    cards.append(card);
  }
  root.append(cards);
  return root;
}
function planDialog(plan) {
  const fields = el('div', 'form-grid');
  fields.append(
    field('نوع الحساب', 'account_type', plan?.account_type || 'merchant', {
      tag: 'select',
      items: [
        ['merchant', 'تاجر'],
        ['customer', 'عميل'],
      ],
    }),
    field('الفئة', 'tier', plan?.tier || 'basic', {
      tag: 'select',
      items: [
        ['basic', 'الأساسية Basic'],
        ['silver', 'الفضية Silver'],
        ['gold', 'الذهبية Gold'],
      ],
    }),
    field('السعر', 'price', plan?.price || '', { dir: 'ltr', max: 21 }),
    field('العملة', 'currency', plan?.currency || 'YER', {
      tag: 'select',
      items: [
        ['YER', 'ريال يمني'],
        ['SAR', 'ريال سعودي'],
        ['USD', 'دولار أمريكي'],
      ],
    }),
    field('المدة بالأيام', 'duration_days', plan?.duration_days || '', {
      type: 'number',
    }),
  );
  const services = el('div');
  services.append(el('label', '', 'الخدمات المشمولة'));
  for (const [id, label] of Object.entries(labels))
    services.append(check(label, id, plan?.services.includes(id) ?? true));
  dialog(
    plan ? 'تعديل الباقة' : 'باقة جديدة',
    [
      field('اسم الباقة', 'name', plan?.name || '', { max: 100 }),
      fields,
      services,
      ...planLimitFields(plan),
      el('h3', '', 'صلاحيات الموظفين المتاحة للتاجر'),
      ...Object.entries(staffPermissionLabels).map(([key, label]) =>
        check(
          label,
          'staff_' + key,
          plan?.staff_permissions?.includes(key) ?? false,
        ),
      ),
      ...Object.entries(planFeatureLabels).map(([key, label]) =>
        check(
          label,
          'feature_' + key,
          plan?.features?.[key] ?? key === 'store_visibility',
        ),
      ),
      el(
        'p',
        'muted',
        'صلاحيات الموظفين تُطبّق في الخادم. خيارات مثل المساعد المالي تبقى إعدادات للميزات التي تتطلب استكمال وحداتها؛ لا تمنحها كميزة عاملة قبل تهيئة خدمتها.',
      ),
      check('متاحة للتفعيل', 'enabled', plan?.enabled ?? true),
      field('سبب الإنشاء أو التعديل', 'reason', '', {
        tag: 'textarea',
        max: 500,
      }),
    ],
    (form) =>
      api('plans' + (plan ? '/' + plan.id : ''), {
        staff_permissions:
          form.get('account_type') === 'merchant'
            ? Object.keys(staffPermissionLabels).filter((key) =>
                form.has('staff_' + key),
              )
            : [],
        account_type: form.get('account_type'),
        tier: form.get('tier'),
        limits: Object.fromEntries(
          Object.keys(planLimitLabels)
            .filter((k) =>
              form.get('account_type') === 'merchant'
                ? !['financial_merchants', 'browsed_stores'].includes(k)
                : ![
                    'customers',
                    'daily_images',
                    'active_staff',
                    'total_staff',
                    'custom_roles',
                  ].includes(k),
            )
            .map((k) => [
              k,
              form.get('limit_' + k) === ''
                ? null
                : Number(form.get('limit_' + k)),
            ]),
        ),
        features: Object.fromEntries(
          Object.keys(planFeatureLabels).map((k) => [
            k,
            form.has('feature_' + k),
          ]),
        ),
        name: form.get('name'),
        price: form.get('price'),
        currency: form.get('currency'),
        duration_days: Number(form.get('duration_days')),
        services: Object.keys(labels).filter((key) => form.has(key)),
        enabled: form.has('enabled'),
        reason: form.get('reason'),
        ...(plan ? { version: plan.version } : {}),
      }),
  );
}
async function subscriptions() {
  const data = await api('subscriptions?' + query()),
    root = el('div');
  root.append(searchToolbar());
  root.append(
    table(
      ['التاجر', 'الباقة المعتمدة', 'البداية', 'النهاية', 'الحالة', 'إجراءات'],
      data.items,
      (row) => {
        const expired = new Date(row.ends_at).getTime() <= Date.now();
        return [
          nameCell(row.verified_display_name, row.merchant_id),
          nameCell(
            row.plan_snapshot.name,
            `${money(row.plan_snapshot.price)} ${row.plan_snapshot.currency}`,
          ),
          date(row.starts_at),
          date(row.ends_at),
          tag(
            expired ? 'منتهي' : statusNames[row.status],
            expired || row.status !== 'active' ? 'gray' : 'green',
          ),
          actions(
            button('تجديد / تغيير', () => navigate('requests')),
            ...(!expired
              ? [
                  button(
                    row.status === 'active' ? 'إيقاف مؤقت' : 'تفعيل',
                    () =>
                      confirmAction(
                        'تغيير حالة الاشتراك',
                        'يؤثر على الخدمات التجارية المشمولة فقط. لا تتغير القيود أو الحقوق المالية.',
                        `subscriptions/${encodeURIComponent(row.merchant_id)}/status`,
                        {
                          status: row.status === 'active' ? 'paused' : 'active',
                          version: row.version,
                          account_type: row.account_type || 'merchant',
                        },
                      ),
                    row.status === 'active'
                      ? 'danger-button small-button'
                      : 'secondary small-button',
                  ),
                ]
              : []),
          ),
        ];
      },
    ),
    pagination(data),
  );
  return root;
}
async function services() {
  const data = await api('services'),
    root = el('div');
  root.append(
    el(
      'div',
      'info-strip',
      'هذه المفاتيح تخص الخدمات التجارية فقط. السداد والموافقات والحقوق المالية الأساسية تبقى متاحة ولا تتغير.',
    ),
  );
  const cards = el('div', 'cards-grid');
  const descriptions = {
    bookings:
      'إيقاف استقبال الحجوزات الجديدة. تبقى الحجوزات القائمة قابلة للمتابعة والإلغاء.',
    storefront:
      'إيقاف عرض المتاجر للعملاء وتحديث واجهاتها. لا تتغير العلاقات أو الحسابات المالية.',
    media_upload:
      'إيقاف تحديث محتوى الاستوديو. المحتوى المنشور يبقى متاحًا ما لم تخفه من الاستوديو.',
  };
  for (const item of data.items) {
    const card = el('article', 'panel service-card'),
      head = el('div', 'panel-head');
    head.append(
      el('h2', '', labels[item.id]),
      tag(item.enabled ? 'مفعلة' : 'متوقفة', item.enabled ? 'green' : 'red'),
    );
    card.append(
      head,
      el('p', '', descriptions[item.id]),
      button(
        item.enabled ? 'إيقاف الخدمة' : 'تفعيل الخدمة',
        () =>
          confirmAction(
            labels[item.id],
            descriptions[item.id],
            'services/' + item.id,
            { enabled: !item.enabled, version: item.version },
          ),
        item.enabled ? 'danger-button' : 'primary',
      ),
    );
    cards.append(card);
  }
  root.append(cards);
  return root;
}
async function operationalIncidents() {
  const data = await api('operational-incidents');
  const root = el('div');
  if (!data.items.length) {
    root.append(empty('لا توجد بلاغات أعطال مسجلة', 'تظهر البلاغات هنا تلقائيًا عندما يسجّلها نظام المراقبة.'));
    return root;
  }
  const services = {finance:'خادم المالية', identity:'الهوية', otp:'التحقق', flutter:'التطبيق'};
  const kinds = {
    server_error:'خطأ في الخادم', slow_request:'طلب بطيء',
    client_error:'خطأ في التطبيق', unhandled_error:'خطأ غير معالج',
    slow_frame:'بطء في الواجهة', sync_failed:'تعذرت المزامنة',
    api_timeout:'انتهت مهلة الاتصال', service_unavailable:'الخدمة غير متاحة',
    service_recovered:'عادت الخدمة',
  };
  root.append(
    el('p', '', 'عرض أحدث ' + count(data.items.length) + ' بلاغ مجمّع (الحد الأقصى ' + count(data.limit) + ').'),
    table(['الخدمة', 'نوع العطل', 'الشدة', 'المسار المنقّح', 'الإصدار', 'التكرار', 'أطول مدة (مللي ثانية)', 'آخر ظهور'],
      data.items, row => [
        services[row.service] ?? 'غير محدد',
        kinds[row.kind] ?? 'غير محدد',
        tag(row.severity === 'error' ? 'خطأ' : 'تحذير', row.severity === 'error' ? 'red' : 'purple'),
        row.route,
        row.release,
        count(row.occurrences),
        count(row.max_duration_ms),
        date(row.last_seen),
      ]),
  );
  return root;
}
async function audit() {
  const source = state.filter || 'finance';
  const data = await api('audit?' + query({ source })),
    root = el('div');
  root.append(
    searchToolbar([
      ['finance', 'إدارة الخدمات والباقات'],
      ['identity', 'إدارة جلسات الحسابات'],
      ['domain', 'الأحداث المالية والتشغيلية'],
    ]),
  );
  root.append(
    table(
      ['المنفذ', 'الإجراء', 'السبب / السجل', 'التاريخ', 'التفاصيل'],
      data.items,
      (row) => [
        row.actor,
        row.action,
        nameCell(row.reason || row.entity_id, row.entity_id),
        date(row.created_at),
        button('عرض', () =>
          dialog(
            'تفاصيل الحدث',
            [
              el('p', 'modal-note', row.reason || row.action),
              el('label', '', 'القيمة السابقة'),
              el(
                'pre',
                'audit-detail',
                JSON.stringify(row.before_value ?? null, null, 2),
              ),
              el('label', '', 'القيمة التالية'),
              el(
                'pre',
                'audit-detail',
                JSON.stringify(row.after_value, null, 2),
              ),
            ],
            null,
          ),
        ),
      ],
    ),
    pagination(data),
  );
  return root;
}

const homeBannerAssets = [
  ['welcome-blue', 'أرحبووووا — الأزرق'],
  ['close-yellow', 'مقوتي قرب المسافة — الأصفر'],
  ['eyes-blue', 'مش عتقدر تغمض عينيك'],
  ['welcome-purple', 'أرحبووووا — البنفسجي'],
  ['close-pink', 'مقوتي قرب المسافة — الوردي'],
  ['welcome-red', 'أرحبووووا — الأحمر'],
  ['happiness-pink', 'ولعتي سر سعادتي'],
];
const homeBannerAudience = [
  ['all','نشر للواجهتين'],
  ['merchant','واجهة التاجر فقط'],
  ['customer','واجهة العميل فقط'],
];

async function homeBannersAdmin() {
  const config = await api('home-banners');
  const root = el('div','panel');
  const form = el('form','home-banners-form');
  const modeField = field('عرض إعلانات الرئيسية','mode',config.use_builtins ? 'builtin' : 'custom',{
    tag:'select',
    items:[['builtin','الإعلانات الأصلية'],['custom','اختيار إعلانات مخصصة']],
  });
  const rows = el('div','home-banner-list');
  const actions = el('div','home-banner-actions');
  const error = el('p','error');
  error.setAttribute('role','alert');
  const reason = field('سبب النشر','reason','',{max:250});
  const publish = el('button','primary','نشر الإعلانات');
  publish.type='submit';
  const items = config.items.map(item=>({...item}));
  let reading = false;
  function redraw() {
    const custom = modeField.querySelector('select').value === 'custom';
    rows.hidden = actions.hidden = !custom;
    rows.replaceChildren();
    if (!items.length)
      rows.append(el('p','info-strip','إذا نشرت قائمة مخصصة فارغة، يختفي شريط الإعلانات من الواجهتين.'));
    for (const [i,item] of items.entries()) {
      const container=el('fieldset','home-banner-row');
      container.append(el('legend','','إعلان '+(i+1)));
      const label=field('وصف الصورة','label',item.label,{max:90});
      const audience=field('نشر في','audience',item.audience,{tag:'select',items:homeBannerAudience});
      label.querySelector('input').oninput=event=>{item.label=event.target.value;};
      audience.querySelector('select').onchange=event=>{item.audience=event.target.value;};
      const source=field('الصورة','source',item.asset_id ?? '',{
        tag:'select',required:false,items:[['','رفع صورة JPEG أو PNG'],...homeBannerAssets],
      });
      source.querySelector('select').onchange=event=>{
        const selected=event.target.value;
        item.asset_id=selected||null;
        if(selected){
          item.data_base64=item.mime=null;
          item.label ||= homeBannerAssets.find(([id])=>id===selected)?.[1] ?? '';
        }
        redraw();
      };
      container.append(label,audience,source);
      if (!item.asset_id) {
        const imageField=field('اختر ملف صورة','image','',{type:'file',required:false});
        const input=imageField.querySelector('input');
        input.accept='image/jpeg,image/png';
        input.onchange=()=>{
          const file=input.files?.[0];
          if (!file || reading) return;
          if (!['image/jpeg','image/png'].includes(file.type) || file.size>300000) {
            error.textContent='اختر صورة JPEG أو PNG بحجم لا يتجاوز 300 كيلوبايت.';
            return;
          }
          const reader=new FileReader();
          reading=publish.disabled=true;
          reader.onerror = () => {
            reading=publish.disabled=false;
            error.textContent='تعذر قراءة الصورة.';
          };
          reader.onload = () => {
            reading=publish.disabled=false;
            if(!items.includes(item)||!imageField.isConnected) return;
            item.mime=file.type;
            item.data_base64=String(reader.result).split(',')[1];
            redraw();
          };
          reader.readAsDataURL(file);
        };
        container.append(imageField);
        if(item.data_base64){
          const image=el('img','home-banner-preview');
          image.alt=item.label || 'معاينة الصورة';
          image.src='data:'+item.mime+';base64,'+item.data_base64;
          container.append(image);
        }
      }
      const order=el('div','home-banner-actions');
      const move=(next)=>{
        [items[i],items[next]]=[items[next],items[i]];
        redraw();
      };
      const up=button('تقديم',()=>move(i-1));
      const down=button('تأخير',()=>move(i+1));
      up.disabled=i===0;
      down.disabled=i===items.length-1;
      order.append(up,down,button('حذف من القائمة',()=>{items.splice(i,1);redraw();}));
      container.append(order);
      rows.append(container);
    }
    add.disabled=items.length>=7;
    for(const input of rows.querySelectorAll('input,select,button')) input.disabled ||= !custom;
  }
  const add=button('+ إضافة إعلان',()=>{
    items.push({label:'',audience:'all',asset_id:null,mime:null,data_base64:null});
    redraw();
  });
  actions.append(add);
  modeField.querySelector('select').onchange=redraw;
  form.append(modeField,rows,actions,reason,error,publish);
  root.append(form);
  const writable = permitted('home_banners.publish');
  redraw();
  if (!writable) {
    for (const control of form.querySelectorAll('input,select,button'))
      control.disabled = true;
    publish.hidden = true;
  }
  form.onsubmit=async(event)=>{
    event.preventDefault();
    if(!writable||reading||publish.disabled)return;
    const use_builtins=modeField.querySelector('select').value==='builtin';
    if(!use_builtins&&items.some(item=>!item.asset_id&&!item.data_base64)){
      error.textContent='أضف صورة لكل إعلان قبل النشر.';
      return;
    }
    publish.disabled=true;
    error.textContent='';
    try{
      await api('home-banners',{
        version:config.version,use_builtins,items:use_builtins?[]:items,reason:reason.querySelector('input').value,
      });
      toast('تم نشر إعلانات الرئيسية.');
      if(state.page==='home_banners')await render();
    }catch(failure){error.textContent=failure.message;}
    finally{publish.disabled=false;}
  };
  return root;
}

function navigate(page) {
  location.hash = page;
}
async function render() {
  if (!state.session) return;
  const serial = ++state.serial,
    page = state.page,
    section = sections[page];
  $('#page-title').textContent = section[0];
  $('#breadcrumb').textContent = section[0];
  $('#page-eyebrow').textContent = section[1];
  $('#page-description').textContent = section[2];
  for (const link of $('#navigation').children) {
    if (link.hash === '#' + page) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  }
  $('#page-actions').replaceChildren(
    ...(page === 'surveys' && permitted('surveys.manage')
      ? [button('+ استبيان جديد', () => surveyDialog(), 'primary')]
      : page === 'plans' && permitted('catalog.write')
        ? [button('+ باقة جديدة', () => planDialog(), 'primary')]
        : []),
  );
  $('#content').replaceChildren(el('div', 'loading'));
  $('#content').setAttribute('aria-busy', 'true');
  $('#page-error').hidden = true;
  $('#refresh').disabled = true;
  try {
    const view =
      page === 'operational_incidents'
        ? await operationalIncidents()
        : page === 'home_banners'
        ? await homeBannersAdmin()
        : page === 'surveys'
        ? await surveysAdmin()
        : page === 'feedback'
          ? await feedbackAdmin()
          : page === 'engagement_settings'
            ? await engagementSettings()
            : page === 'staff'
              ? await staffAdmin()
              : page === 'requests'
                ? await billingRequests()
                : page === 'billing_settings'
                  ? await billingSettings()
                  : page === 'deposits'
                    ? await deposits()
                    : page === 'overview'
                      ? await overview()
                      : page === 'merchants'
                        ? await accounts('merchant')
                        : page === 'customers'
                          ? await accounts('customer')
                          : page === 'stores'
                            ? await stores()
                            : page === 'studio'
                              ? await studio()
                              : page === 'plans' && permitted('catalog.write')
                                ? await plans()
                                : page === 'subscriptions'
                                  ? await subscriptions()
                                  : page === 'services'
                                    ? await services()
                                    : page === 'audit'
                                      ? await audit()
                                      : await genericList(page);
    if (serial !== state.serial || !state.session) return;
    $('#content').replaceChildren(view);
    $('#last-update').textContent =
      'آخر تحديث ' +
      new Intl.DateTimeFormat('ar', {
        hour: '2-digit',
        minute: '2-digit',
      }).format(new Date());
  } catch (failure) {
    if (serial !== state.serial || !state.session) return;
    $('#content').replaceChildren(
      empty('تعذر تحميل البيانات', 'تحقق من اتصال الخدمة ثم اضغط تحديث.'),
    );
    $('#page-error').textContent =
      failure.message || 'الخدمة غير متاحة حاليًا.';
    $('#page-error').hidden = false;
  } finally {
    if (serial === state.serial) {
      $('#refresh').disabled = false;
      $('#content').setAttribute('aria-busy', 'false');
    }
  }
}
function start(session) {
  state.session = session;
  const permissions = session.permissions || [];
  const allowed = (id) =>
    permissions.includes('*') ||
    (id === 'home_banners' && permissions.includes('home_banners.read')) ||
    (id === 'staff' && permissions.includes('staff.admin.read')) ||
    (id === 'surveys' && permissions.includes('surveys.read')) ||
    (id === 'feedback' && permissions.includes('feedback.read')) ||
    (id === 'engagement_settings' && permissions.includes('engagement.read')) ||
    (['requests', 'deposits', 'billing_settings'].includes(id)
      ? permissions.includes('billing.read')
      : id === 'plans'
        ? permissions.includes('catalog.read')
        : id === 'subscriptions'
          ? permissions.includes('subscriptions.read')
          : false);
  for (const link of document.querySelectorAll('#navigation a'))
    link.hidden = !allowed(link.hash.slice(1));

  $('#admin-name').textContent = session.username;
  $('#environment-label').textContent =
    session.environmentLabel || 'مساحة إدارة خاصة';
  $('#login').hidden = true;
  $('#workspace').hidden = false;
  state.page = Object.hasOwn(sections, location.hash.slice(1))
    ? location.hash.slice(1)
    : 'overview';
  if (!allowed(state.page))
    state.page = Object.keys(sections).find(allowed) || 'requests';
  render();
}
for (const [id, section] of Object.entries(sections)) {
  const link = el('a');
  link.href = '#' + id;
  link.append(icon(section[3]), el('span', '', section[0]));
  $('#navigation').append(link);
}
$('#today').textContent = new Intl.DateTimeFormat('ar', {
  weekday: 'long',
  day: 'numeric',
  month: 'long',
}).format(new Date());
$('#login-form').onsubmit = async (event) => {
  event.preventDefault();
  const submit = $('#login-form button');
  submit.disabled = true;
  $('#login-error').textContent = '';
  try {
    const form = new FormData($('#login-form'));
    const session = await api('login', {
      username: form.get('username'),
      password: form.get('password'),
    });
    $('#login-form').elements.password.value = '';
    start(session);
  } catch (failure) {
    $('#login-error').textContent = failure.message || 'تعذر الاتصال بالخدمة.';
  } finally {
    submit.disabled = false;
  }
};
$('#logout').onclick = async () => {
  try {
    await api('logout', {});
    loginScreen();
  } catch (failure) {
    toast(failure.message);
  }
};
$('#refresh').onclick = render;
function sidebarAccessibility() {
  const closed =
    matchMedia('(max-width:850px)').matches &&
    !$('#sidebar').classList.contains('open');
  $('#sidebar').inert = closed;
  if (closed) $('#sidebar').setAttribute('aria-hidden', 'true');
  else $('#sidebar').removeAttribute('aria-hidden');
}
matchMedia('(max-width:850px)').addEventListener(
  'change',
  sidebarAccessibility,
);
sidebarAccessibility();
$('#sidebar-close').onclick = () => {
  $('#sidebar').classList.remove('open');
  $('#menu-toggle').setAttribute('aria-expanded', 'false');
  sidebarAccessibility();
  $('#menu-toggle').focus();
};
$('#menu-toggle').onclick = () => {
  const open = $('#sidebar').classList.toggle('open');
  $('#menu-toggle').setAttribute('aria-expanded', String(open));
  sidebarAccessibility();
};
$('#modal').addEventListener('cancel', (event) => {
  if ($('#modal-submit').disabled) event.preventDefault();
});
$('#modal-close').onclick = $('#modal-cancel').onclick = () =>
  $('#modal').close();
window.addEventListener('hashchange', () => {
  const page = location.hash.slice(1);
  if (!Object.hasOwn(sections, page)) return;
  state.page = page;
  state.q = '';
  state.filter = '';
  state.offset = 0;
  $('#sidebar').classList.remove('open');
  $('#menu-toggle').setAttribute('aria-expanded', 'false');
  sidebarAccessibility();
  render();
});
setInterval(() => {
  if (
    state.session &&
    state.page === 'overview' &&
    !document.hidden &&
    !$('#modal').open
  )
    render();
}, 60000);
api('session')
  .then(start)
  .catch((failure) => {
    if (!state.session)
      loginScreen(
        failure.message.includes('تسجيل الدخول') ? '' : failure.message,
      );
  });

const requestStatuses = {
  new: 'جديد',
  reviewing: 'قيد المراجعة',
  verifying: 'التحقق من الإيداع',
  clarification: 'يحتاج إلى توضيح',
  active: 'معتمد ومفعل',
  rejected: 'مرفوض',
  cancelled: 'ملغي',
};
const permitted = (key) =>
  state.session?.permissions?.some((p) => p === '*' || p === key);
async function billingRequests() {
  const data = await api('billing/requests?offset=' + state.offset),
    root = el('div');
  root.append(
    el(
      'p',
      'info-strip',
      'صورة الإيصال لا تثبت وصول الأموال. يلزم تسجيل إيداع متحقق منه، ثم اعتماده بصلاحية مستقلة.',
    ),
  );
  const counts = el('div', 'plan-features');
  for (const item of data.counts)
    counts.append(tag(`${requestStatuses[item.status]}: ${count(item.count)}`));
  root.append(counts);
  root.append(
    table(
      ['الحساب والطلب', 'الباقة المثبتة', 'المرجع', 'الحالة', 'الإجراء'],
      data.items,
      (row) => [
        nameCell(
          row.account_name,
          `${row.account_type === 'merchant' ? 'تاجر' : 'عميل'} · ${row.id}`,
        ),
        nameCell(
          row.plan_snapshot.name,
          `${money(row.plan_snapshot.price)} ${row.plan_snapshot.currency} · ${count(row.plan_snapshot.duration_days)} يوم`,
        ),
        row.reference || 'بلا مرجع: تحقق يدوي',
        tag(requestStatuses[row.status]),
        actions(button('تفاصيل ومراجعة', () => requestDialog(row))),
      ],
    ),
    pagination(data),
  );
  return root;
}
async function requestDialog(row) {
  const nodes = [
    el(
      'p',
      'modal-note',
      `الطلب ${row.id} · ${requestStatuses[row.status]} · تاريخ الإيداع ${date(row.deposit_date)}`,
    ),
  ];
  nodes.push(el('p', '', row.user_message || 'لا توجد ملاحظة من المستخدم.'));
  if (row.receipt_mime) {
    const img = el('img');
    img.src = `/admin/api/billing/requests/${row.id}/proof`;
    img.alt = 'إيصال للمراجعة؛ ليس تأكيد وصول';
    img.className = 'receipt-preview';
    nodes.push(img);
  }
  const history = (await api(`billing/requests/${row.id}/proofs`)).items;
  for (const proof of history) {
    const link = el('a', 'text-link', 'إيصال سابق — ' + date(proof.created_at));
    link.href = `/admin/api/billing/proofs/${proof.id}`;
    link.target = '_blank';
    link.rel = 'noopener noreferrer';
    nodes.push(link);
  }
  if (row.admin_message) nodes.push(el('p', '', row.admin_message));
  nodes.push(
    el('pre', 'audit-json', JSON.stringify(row.plan_snapshot, null, 2)),
  );
  if (
    ['active', 'rejected', 'cancelled'].includes(row.status) ||
    !permitted('billing.review')
  ) {
    dialog('تفاصيل طلب الاشتراك', nodes, async () => ({}), 'إغلاق');
    return;
  }
  nodes.push(
    field('إجراء المراجعة', 'status', 'verifying', {
      tag: 'select',
      items: ['reviewing', 'verifying', 'clarification', 'rejected'].map(
        (s) => [s, requestStatuses[s]],
      ),
    }),
    field('سبب القرار / رسالة للمستخدم', 'reason', '', {
      tag: 'textarea',
      max: 500,
    }),
  );
  const controls = el('div', 'form-grid');
  if (permitted('billing.verify') && row.receipt_mime)
    controls.append(
      button('تسجيل إيداع متحقق منه', () => {
        $('#modal').close();
        verifyDialog(row);
      }),
    );
  if (permitted('billing.activate') && row.receipt_mime)
    controls.append(
      button('اعتماد الإيداع وتفعيل الاشتراك', async () => {
        $('#modal').close();
        const items = (await api('billing/deposits')).items.filter(
          (d) => d.status === 'verified' && d.verified_for_request === row.id,
        );
        if (!items.length) {
          toast('سجّل إيداعًا متحققًا منه لهذا الطلب أولًا.');
          return;
        }
        dialog(
          'التفعيل بعد التحقق',
          [
            el(
              'p',
              'modal-note',
              'سيُستهلك الإيداع مرة واحدة. التجديد يلتزم بسياسة المدة المعتمدة، والترقية لا تحتسب فرقًا ماليًا تلقائيًا.',
            ),
            field('الإيداع المتحقق منه', 'deposit_id', items[0].id, {
              tag: 'select',
              items: items.map((d) => [
                d.id,
                `${d.reference} · ${d.amount} ${d.currency}`,
              ]),
            }),
            field('سبب الاعتماد', 'reason', '', { tag: 'textarea', max: 500 }),
          ],
          (form) =>
            api(`billing/requests/${row.id}/approve`, {
              deposit_id: form.get('deposit_id'),
              version: row.version,
              reason: form.get('reason'),
            }),
          'اعتماد وتفعيل',
        );
      }),
    );
  nodes.push(controls);
  dialog(
    'مراجعة طلب الاشتراك',
    nodes,
    (form) =>
      api(`billing/requests/${row.id}/review`, {
        status: form.get('status'),
        version: row.version,
        reason: form.get('reason'),
      }),
    'حفظ قرار المراجعة',
  );
}
function verifyDialog(row) {
  dialog(
    'توثيق وصول الإيداع',
    [
      el(
        'p',
        'modal-note',
        'تحقق من كشف البنك أو مزود الدفع خارج التطبيق أولًا. لا تعتمد على صورة الإيصال وحدها. المبلغ المتحقق يجب أن يغطي السعر بنفس العملة.',
      ),
      field(
        'مرجع التحويل أو المرجع الداخلي الموثق',
        'reference',
        row.reference || '',
        { max: 160 },
      ),
      check(
        'سجل داخلي موثق لطلب بلا مرجع / تسوية يدوية',
        'internal_reference',
        !row.reference,
      ),
      field('المبلغ الذي وصل فعليًا', 'amount', '', { max: 21, dir: 'ltr' }),
      field('العملة', 'currency', row.plan_snapshot.currency, {
        tag: 'select',
        items: [[row.plan_snapshot.currency, row.plan_snapshot.currency]],
      }),
      field(
        'تاريخ الإيداع المتحقق منه',
        'deposit_date',
        row.deposit_date?.slice(0, 10) || '',
        { type: 'date' },
      ),
      field('دليل التحقق: مرجع كشف الحساب أو السجل الداخلي', 'evidence', '', {
        tag: 'textarea',
        max: 500,
      }),
      field('سبب التسجيل', 'reason', '', { tag: 'textarea', max: 500 }),
    ],
    (form) =>
      api(`billing/requests/${row.id}/verify-deposit`, {
        reference: form.get('reference'),
        internal_reference: form.has('internal_reference'),
        amount: form.get('amount'),
        currency: form.get('currency'),
        deposit_date: form.get('deposit_date'),
        evidence: form.get('evidence'),
        reason: form.get('reason'),
        version: row.version,
      }),
    'تسجيل إيداع متحقق منه',
  );
}
async function deposits() {
  const data = await api('billing/deposits'),
    root = el('div');
  root.append(
    table(
      ['مرجع الإيداع', 'المبلغ', 'الحالة', 'التحقق', 'طلب الاستخدام'],
      data.items,
      (d) => [
        d.reference,
        `${d.amount} ${d.currency}`,
        tag(
          d.status === 'used' ? 'مستخدم' : 'متحقق منه',
          d.status === 'used' ? 'gray' : 'green',
        ),
        nameCell(d.verified_by, date(d.deposit_date)),
        d.used_by_request || 'لم يستخدم',
      ],
    ),
  );
  return root;
}
async function billingSettings() {
  const data = await api('billing/settings'),
    root = el('div');
  root.append(el('h2', '', 'الفترة التجريبية'));
  for (const trial of data.trials || []) {
    root.append(
      el(
        'p',
        '',
        `${trial.account_type === 'merchant' ? 'تاجر' : 'عميل'}: ${trial.enabled ? 'مفعلة' : 'معطلة'}`,
      ),
    );
    if (permitted('billing.policy'))
      root.append(
        button(
          'إعداد تجربة ' +
            (trial.account_type === 'merchant' ? 'التاجر' : 'العميل'),
          () => trialDialog(trial),
        ),
      );
  }
  root.append(
    el(
      'p',
      'info-strip',
      'لا توجد أسعار أو حسابات استلام افتراضية. اضبطها قبل إتاحة الاشتراك. الحدود محفوظة لكل نسخة باقة؛ تُضبط صلاحيات الموظفين من الباقة، وتدار الاستبيانات والآراء من أقسامها المستقلة.',
    ),
  );
  root.append(
    el('h2', '', 'سياسة المدة'),
    el(
      'p',
      '',
      `التجديد: ${data.policy.renewal_mode || 'غير مهيأ'}؛ الترقية: ${data.policy.upgrade_mode || 'غير مهيأ'}`,
    ),
  );
  if (permitted('billing.policy'))
    root.append(
      button('ضبط سياسة المدة', () =>
        dialog(
          'سياسة التجديد والترقية',
          [
            field(
              'التجديد',
              'renewal_mode',
              data.policy.renewal_mode || 'append',
              {
                tag: 'select',
                items: [
                  ['append', 'بعد نهاية الاشتراك الحالي'],
                  ['replace', 'من وقت الاعتماد'],
                ],
              },
            ),
            field(
              'الترقية',
              'upgrade_mode',
              data.policy.upgrade_mode || 'immediate',
              {
                tag: 'select',
                items: [
                  ['immediate', 'فور الاعتماد دون احتساب فرق تلقائي'],
                  ['after_current', 'بعد نهاية الاشتراك الحالي'],
                ],
              },
            ),
            check(
              'اشتراك مطلوب للعمليات الجديدة — لا يمس السجلات والقرارات العالقة',
              'require_subscription',
              data.policy.require_subscription,
            ),
            field(
              'طبّق على الحسابات المسجلة منذ — فارغ يعني جميع الحسابات',
              'enforcement_since',
              dateTimeLocal(data.policy.enforcement_since),
              { type: 'datetime-local', required: false },
            ),
            field(
              'حد الطلبات المفتوحة لكل حساب — حماية من التكرار',
              'max_pending_requests',
              data.policy.max_pending_requests,
              { type: 'number', min: 1, numberMax: 100 },
            ),
            field('سبب التغيير', 'reason', '', { tag: 'textarea', max: 500 }),
          ],
          (f) =>
            api('billing/policy', {
              max_pending_requests: Number(f.get('max_pending_requests')),
              require_subscription: f.has('require_subscription'),
              enforcement_since: f.get('enforcement_since')
                ? new Date(f.get('enforcement_since')).toISOString()
                : null,
              renewal_mode: f.get('renewal_mode'),
              upgrade_mode: f.get('upgrade_mode'),
              version: data.policy.version,
              reason: f.get('reason'),
            }),
        ),
      ),
    );
  root.append(
    el('h2', '', 'حسابات الإيداع'),
    table(
      ['المزود', 'الحساب المستلم', 'الاسم', 'تعليمات الدفع', 'الحالة'],
      data.accounts,
      (a) => [
        a.provider,
        a.recipient,
        a.label,
        a.instructions,
        permitted('billing.accounts')
          ? button(a.enabled ? 'إيقاف استقبال طلبات جديدة' : 'تفعيل', () =>
              confirmAction(
                'إتاحة حساب الإيداع',
                'تظل الطلبات السابقة وإثباتاتها متاحة للمراجعة.',
                `billing/payment-accounts/${a.id}/status`,
                { enabled: !a.enabled, version: a.version },
              ),
            )
          : tag(a.enabled ? 'مفعل' : 'معطل'),
      ],
    ),
  );
  if (permitted('billing.accounts'))
    root.append(
      button('إضافة حساب استلام', () =>
        dialog(
          'حساب إيداع جديد',
          [
            field('البنك أو مزود الدفع: معرف ثابت', 'provider', '', {
              max: 100,
            }),
            field('الحساب المستلم / IBAN', 'recipient', '', { max: 200 }),
            field('اسم يظهر للمستخدم', 'label', '', { max: 160 }),
            field('تعليمات الدفع للمستخدم', 'instructions', '', {
              tag: 'textarea',
              max: 1000,
            }),
            field('سبب الإضافة', 'reason', '', { tag: 'textarea', max: 500 }),
          ],
          (f) =>
            api('billing/payment-accounts', Object.fromEntries(f.entries())),
        ),
      ),
    );
  root.append(
    el(
      'p',
      'muted',
      'تُضبط أعداد الاستخدام والموظفين من نموذج تعديل الباقة. الحقل الفارغ يعني غير محدود؛ لا تفرض أعدادًا مقترحة تلقائيًا.',
    ),
  );
  return root;
}

const planLimitLabels = {
  customers: 'العملاء المسموح إضافتهم — للتاجر',
  operations: 'العمليات خلال الدورة',
  daily_images: 'صور العروض يوميًا — للتاجر',
  active_staff: 'الموظفون النشطون — للتاجر',
  total_staff: 'إجمالي الموظفين — للتاجر',
  custom_roles: 'الأدوار المخصصة — للتاجر',
  financial_merchants: 'التجار المرتبطون ماليًا — للعميل',
  browsed_stores: 'متاجر التصفح العام خلال الدورة — للعميل',
};
const planFeatureLabels = {
  store_visibility: 'ظهور المتجر',
  analytics: 'التحليلات',
  financial_assistant: 'المساعد المالي',
  alerts: 'التنبيهات',
  reports: 'التقارير',
  marketing: 'التسويق',
  advertising: 'الإعلانات',
  customer_ratings: 'تقييم العملاء',
  likes: 'الإعجاب',
  ratings: 'التقييم',
  sharing: 'المشاركة',
  favorites: 'المفضلة',
  following: 'المتابعة',
};
function planLimitFields(plan) {
  return [
    el('h3', '', 'حدود الاستخدام — اترك الحقل فارغًا لغير محدود'),
    ...Object.entries(planLimitLabels).map(([key, label]) =>
      field(label, 'limit_' + key, plan?.limits?.[key] ?? '', {
        type: 'number',
        min: 0,
        numberMax: 2147483647,
        required: false,
      }),
    ),
  ];
}

async function trialDialog(trial) {
  const plans = (await api('plans')).items.filter(
    (p) => p.account_type === trial.account_type,
  );
  if (!plans.length) {
    toast('أنشئ باقة تخص هذا النوع أولًا.');
    return;
  }
  dialog(
    'إعداد فترة التجربة',
    [
      check('تفعيل للمستخدمين الجدد المؤهلين', 'enabled', trial.enabled),
      field('باقة ميزات التجربة', 'plan_id', trial.plan_id || plans[0].id, {
        tag: 'select',
        items: plans.map((p) => [p.id, p.name]),
      }),
      field('مدة التجربة بالأيام', 'duration_days', trial.duration_days ?? '', {
        type: 'number',
      }),
      field(
        'تاريخ ووقت بدء أهلية الحسابات الجديدة',
        'eligible_since',
        dateTimeLocal(trial.eligible_since),
        { type: 'datetime-local' },
      ),
      field(
        'التنبيه داخل التطبيق قبل النهاية بالساعات',
        'reminder_hours',
        trial.reminder_hours ?? '',
        { type: 'number', min: 0, numberMax: 8760 },
      ),
      field(
        'حد العمليات أثناء التجربة — فارغ يعني حد الباقة المختارة',
        'operations',
        trial.limits?.operations ?? '',
        { type: 'number', min: 0, numberMax: 2147483647, required: false },
      ),
      ...(trial.account_type === 'merchant'
        ? [
            field(
              'الموظفون النشطون أثناء التجربة — فارغ يعني حد الباقة',
              'active_staff',
              trial.limits?.active_staff ?? '',
              {
                type: 'number',
                min: 0,
                numberMax: 2147483647,
                required: false,
              },
            ),
          ]
        : []),
      field('سبب الإعداد', 'reason', '', { tag: 'textarea', max: 500 }),
    ],
    (f) =>
      api('billing/trials', {
        account_type: trial.account_type,
        version: trial.version,
        enabled: f.has('enabled'),
        plan_id: f.get('plan_id'),
        duration_days: Number(f.get('duration_days')),
        eligible_since: new Date(f.get('eligible_since')).toISOString(),
        reminder_hours: Number(f.get('reminder_hours')),
        limits: Object.fromEntries(
          ['operations', 'active_staff']
            .filter((k) => f.get(k) !== null && f.get(k) !== '')
            .map((k) => [k, Number(f.get(k))]),
        ),
        reason: f.get('reason'),
      }),
  );
}

const staffPermissionLabels = {
  'clients.read': 'عرض العملاء',
  'clients.create': 'إضافة عميل',
  'clients.edit': 'تعديل اسم العميل',
  'debts.create': 'إضافة دين',
  'payments.create': 'تسجيل مبلغ مدفوع',
  'operations.own.read': 'عرض عمليات الموظف فقط',
  'operations.read': 'عرض جميع العمليات',
  'balances.read': 'عرض الأرصدة',
  'pending.read': 'عرض العالق',
  'merchant.decisions': 'قرارات من جهة التاجر فقط',
  'statements.read': 'عرض كشوف الحساب',
  'statements.export': 'تصدير كشوف الحساب',
  'reports.read': 'التقارير المالية',
  'reports.own.read': 'ملخص عملياته المعتمدة فقط',
  'store.read': 'عرض المتجر',
  'store.edit': 'تعديل المتجر',
  'offers.edit': 'إدارة العروض',
  'media.edit': 'الصور والبانر',
  'bookings.read': 'عرض الحجوزات',
  'bookings.manage': 'إدارة الحجوزات',
  'staff.read': 'عرض الموظفين',
  'staff.manage': 'دعوة وتعطيل الموظفين',
  'staff.permissions': 'تعديل صلاحيات الموظفين',
  'staff.activity': 'نشاط الموظفين',
};
async function staffAdmin() {
  const data = await api('staff'),
    root = el('div');
  root.append(
    el(
      'p',
      'info-strip',
      'تعديل القالب يؤثر على الاختيارات الجديدة، ولا يغير صلاحيات الموظفين الحاليين تلقائيًا. الباقة والتفويض الخاص بالعضوية يحددان الصلاحية الفعلية.',
    ),
  );
  const totals = el('div', 'plan-features');
  for (const entry of data.counts || [])
    totals.append(
      tag(
        `${{ active: 'النشطون', invited: 'الدعوات', disabled: 'المعطلون', removed: 'أزيل ارتباطهم' }[entry.status]}: ${entry.count}`,
      ),
    );
  root.append(totals);
  root.append(
    table(
      ['الموظف', 'المتجر', 'الحالة', 'آخر نشاط', 'الصلاحيات', 'إجراءات'],
      data.items,
      (m) => [
        nameCell(m.name, m.phone),
        m.merchant_name,
        tag(
          {
            active: 'نشط',
            invited: 'مدعو',
            disabled: 'معطل',
            removed: 'أزيل الارتباط',
          }[m.status],
        ),
        date(m.last_seen_at),
        count(m.permissions.length),
        permitted('staff.admin.write') &&
        ['active', 'disabled'].includes(m.status) &&
        m.employee_id
          ? button(m.status === 'active' ? 'تعطيل' : 'إعادة تفعيل', () =>
              confirmAction(
                'حالة الموظف',
                'تطبق العضوية الجديدة على كل طلب لاحق، وتبقى العمليات السابقة محفوظة.',
                'staff/' + m.id + '/status',
                {
                  version: m.version,
                  status: m.status === 'active' ? 'disabled' : 'active',
                },
              ),
            )
          : '—',
      ],
    ),
  );
  root.append(el('h2', '', 'الأدوار الجاهزة'));
  for (const role of data.templates) {
    const card = el('section', 'panel');
    card.append(
      el('h3', '', role.name),
      el(
        'p',
        '',
        role.permissions.map((p) => data.permission_labels[p]).join('، '),
      ),
    );
    if (permitted('staff.admin.write'))
      card.append(
        button('تعديل القالب', () =>
          dialog(
            'تعديل قالب ' + role.name,
            [
              field('اسم الدور', 'name', role.name, { max: 160 }),
              ...Object.entries(data.permission_labels).map(([p, label]) =>
                check(label, p, role.permissions.includes(p)),
              ),
              field('سبب التعديل', 'reason', '', { tag: 'textarea', max: 500 }),
            ],
            (f) =>
              api('staff/templates/' + role.id, {
                name: f.get('name'),
                permissions: Object.keys(data.permission_labels).filter((p) =>
                  f.has(p),
                ),
                version: role.version,
                reason: f.get('reason'),
              }),
          ),
        ),
      );
    root.append(card);
  }
  return root;
}

const questionKinds = {
  single: 'اختيار إجابة واحدة',
  multiple: 'اختيار عدة إجابات',
  rating: 'تقييم من 1 إلى 5',
  short_text: 'إجابة نصية قصيرة',
  long_text: 'إجابة نصية طويلة',
  yes_no: 'نعم أو لا',
  scale: 'مقياس رضا',
};
const surveyStates = {
  draft: 'مسودة',
  published: 'منشور',
  paused: 'موقوف',
  closed: 'مغلق',
};
const feedbackStates = {
  new: 'جديد',
  reviewing: 'قيد المراجعة',
  in_progress: 'قيد التنفيذ',
  done: 'تم التنفيذ',
  rejected: 'مرفوض',
  closed: 'مغلق',
};
function dateTimeLocal(value) {
  if (!value) return '';
  const dateValue = new Date(value);
  return new Date(dateValue.getTime() - dateValue.getTimezoneOffset() * 60000)
    .toISOString()
    .slice(0, 16);
}
async function surveysAdmin() {
  const data = await api('engagement/surveys?offset=' + state.offset),
    root = el('div');
  root.append(
    el(
      'p',
      'info-strip',
      'بعد بدء المسودات أو الإجابات يُقفل محتوى الاستبيان. استخدم إصدارًا جديدًا للتغيير الجوهري. نتائج المجهول لا تكشف هوية المشاركين أو الشرائح الصغيرة.',
    ),
  );
  root.append(
    table(
      ['الاستبيان', 'الجمهور والخصوصية', 'الفترة', 'الحالة', 'الإجراء'],
      data.items,
      (s) => [
        nameCell(s.title, 'إصدار ' + s.edition),
        s.anonymous
          ? 'مجهول · ' +
            (s.audience.roles.length === 2
              ? 'الجميع'
              : s.audience.roles[0] === 'merchant'
                ? 'تجار'
                : 'عملاء')
          : 'مرتبط بالحساب',
        date(s.starts_at) + ' — ' + date(s.ends_at),
        tag(surveyStates[s.status]),
        actions(
          button('تفاصيل وتعديل', async () =>
            surveyDialog(await api('engagement/surveys/' + s.id)),
          ),
          ...(permitted('surveys.results')
            ? [button('النتائج', () => surveyReport(s.id))]
            : []),
          ...(permitted('surveys.manage')
            ? [
                button('نسخة جديدة', () =>
                  confirmAction(
                    'إصدار جديد',
                    'تظل الإجابات السابقة مع إصدارها، ويبدأ الإصدار الجديد مسودة.',
                    `engagement/surveys/${s.id}/clone`,
                    {},
                  ),
                ),
                ...(!s.locked_at
                  ? [button('صورة الاستبيان', () => surveyImageDialog(s))]
                  : []),
              ]
            : []),
        ),
      ],
    ),
    pagination(data),
  );
  return root;
}
function newQuestion() {
  return {
    id: crypto.randomUUID(),
    label: '',
    type: 'single',
    required: true,
    min_value: null,
    max_value: null,
    max_choices: null,
    options: [
      { id: crypto.randomUUID(), label: '' },
      { id: crypto.randomUUID(), label: '' },
    ],
  };
}
function surveyDialog(survey) {
  const model = structuredClone(survey?.questions || [newQuestion()]),
    locked = !!survey?.locked_at,
    editor = el('div', 'survey-editor');
  const readonly = !permitted('surveys.manage');
  function draw() {
    editor.replaceChildren();
    for (const [index, q] of model.entries()) {
      const card = el('fieldset', 'question-card');
      card.disabled = locked || readonly;
      card.append(el('legend', '', `السؤال ${index + 1}`));
      const label = field('نص السؤال', 'question_' + q.id, q.label, {
        max: 500,
      });
      label.querySelector('input').oninput = (e) => (q.label = e.target.value);
      const type = field('نوع السؤال', 'type_' + q.id, q.type, {
        tag: 'select',
        items: Object.entries(questionKinds),
      });
      type.querySelector('select').onchange = (e) => {
        q.type = e.target.value;
        if (['single', 'multiple'].includes(q.type) && !q.options.length)
          q.options = [
            { id: crypto.randomUUID(), label: '' },
            { id: crypto.randomUUID(), label: '' },
          ];
        draw();
      };
      const required = check('إجباري', 'required_' + q.id, q.required);
      required.querySelector('input').onchange = (e) =>
        (q.required = e.target.checked);
      card.append(label, type, required);
      if (['single', 'multiple'].includes(q.type)) {
        const options = field(
          'خيارات الإجابة — كل خيار في سطر',
          'options_' + q.id,
          q.options.map((o) => o.label).join('\n'),
          { tag: 'textarea', max: 6000 },
        );
        options.querySelector('textarea').oninput = (e) => {
          q.options = e.target.value.split('\n').map((label, i) => ({
            id: q.options[i]?.id || crypto.randomUUID(),
            label,
          }));
        };
        card.append(options);
        if (q.type === 'multiple') {
          const max = field(
            'أقصى عدد اختيارات — فارغ يعني جميع الخيارات',
            'max_' + q.id,
            q.max_choices ?? '',
            { type: 'number', min: 1, numberMax: 30, required: false },
          );
          max.querySelector('input').oninput = (e) =>
            (q.max_choices =
              e.target.value === '' ? null : Number(e.target.value));
          card.append(max);
        }
      }
      if (q.type === 'scale') {
        for (const [key, label] of [
          ['min_value', 'أقل قيمة'],
          ['max_value', 'أعلى قيمة'],
        ]) {
          const input = field(label, key + '_' + q.id, q[key] ?? '', {
            type: 'number',
            min: 0,
            numberMax: 100,
          });
          input.querySelector('input').oninput = (e) =>
            (q[key] = Number(e.target.value));
          card.append(input);
        }
      }
      card.append(
        actions(
          button('أعلى', () => {
            if (index) {
              [model[index - 1], model[index]] = [
                model[index],
                model[index - 1],
              ];
              draw();
            }
          }),
          button('أسفل', () => {
            if (index < model.length - 1) {
              [model[index + 1], model[index]] = [
                model[index],
                model[index + 1],
              ];
              draw();
            }
          }),
          button(
            'حذف السؤال',
            () => {
              if (model.length > 1) {
                model.splice(index, 1);
                draw();
              }
            },
            'danger-button small-button',
          ),
        ),
      );
      editor.append(card);
    }
  }
  draw();
  const audience = survey?.audience || {
    roles: ['merchant', 'customer'],
    tiers: [],
    region: null,
    activity: null,
  };
  const group = el('fieldset', 'form-grid');
  group.disabled = locked || readonly;
  group.append(
    field('عنوان الاستبيان', 'title', survey?.title || '', { max: 160 }),
    field('الوصف', 'description', survey?.description || '', {
      tag: 'textarea',
      max: 2000,
      required: false,
    }),
    field(
      'الجمهور',
      'audience_role',
      audience.roles.length === 2 ? 'all' : audience.roles[0],
      {
        tag: 'select',
        items: [
          ['all', 'الجميع'],
          ['merchant', 'التجار فقط'],
          ['customer', 'العملاء فقط'],
        ],
      },
    ),
    field('نشاط محدد — اختياري', 'activity', audience.activity || '', {
      max: 160,
      required: false,
    }),
    field('منطقة محددة — اختياري', 'region', audience.region || '', {
      max: 160,
      required: false,
    }),
    ...['basic', 'silver', 'gold'].map((t, i) =>
      check(
        ['الأساسية', 'الفضية', 'الذهبية'][i],
        'audience_' + t,
        audience.tiers.includes(t),
      ),
    ),
    check(
      'إجابات مجهولة دون ربطها باسم الحساب',
      'anonymous',
      survey?.anonymous ?? false,
    ),
    field('بداية الاستبيان', 'starts_at', dateTimeLocal(survey?.starts_at), {
      type: 'datetime-local',
    }),
  );
  const fields = [
    ...(locked
      ? [
          el(
            'p',
            'info-strip',
            'بدأت المشاركة؛ المحتوى والجمهور مقفلان. أنشئ إصدارًا جديدًا لتغيير الأسئلة.',
          ),
        ]
      : []),
    group,
    editor,
  ];
  if (!locked && !readonly)
    fields.push(
      button('+ سؤال', () => {
        if (model.length < 80) {
          model.push(newQuestion());
          draw();
        }
      }),
    );
  fields.push(
    field('النهاية', 'ends_at', dateTimeLocal(survey?.ends_at), {
      type: 'datetime-local',
    }),
    field('حالة النشر', 'status', survey?.status || 'draft', {
      tag: 'select',
      items: Object.entries(surveyStates),
    }),
    check(
      'السماح بتعديل الإجابة قبل الإغلاق',
      'allow_edit',
      survey?.allow_edit ?? false,
    ),
    check('إشعار الجمهور عند النشر وفق الإعدادات', 'notify_audience', false),
    field('سبب الإنشاء أو التعديل', 'reason', '', {
      tag: 'textarea',
      max: 500,
    }),
  );
  const preview = el('p', 'muted');
  if (!locked && !readonly)
    fields.push(
      button('حساب الجمهور', async () => {
        try {
          const f = new FormData($('#modal-form'));
          preview.textContent =
            'الحسابات المستهدفة: ' +
            (
              await api('engagement/audience-count', {
                audience: audienceValue(f),
              })
            ).count;
        } catch (e) {
          toast(e.message);
        }
      }),
      preview,
    );
  function audienceValue(f) {
    return {
      roles:
        f.get('audience_role') === 'all'
          ? ['merchant', 'customer']
          : [f.get('audience_role')],
      tiers: ['basic', 'silver', 'gold'].filter((t) => f.has('audience_' + t)),
      region: f.get('region') || null,
      activity: f.get('activity') || null,
    };
  }
  dialog(
    survey ? 'تفاصيل الاستبيان' : 'استبيان جديد',
    fields,
    readonly
      ? null
      : (f) =>
          api('engagement/surveys' + (survey ? '/' + survey.id : ''), {
            title: locked ? survey.title : f.get('title'),
            description: locked ? survey.description : f.get('description'),
            audience: locked ? audience : audienceValue(f),
            anonymous: locked ? survey.anonymous : f.has('anonymous'),
            starts_at: locked
              ? survey.starts_at
              : new Date(f.get('starts_at')).toISOString(),
            ends_at: new Date(f.get('ends_at')).toISOString(),
            status: f.get('status'),
            allow_edit: f.has('allow_edit'),
            notify_audience: f.has('notify_audience'),
            questions: model,
            reason: f.get('reason'),
            ...(survey ? { version: survey.version } : {}),
          }),
  );
}
function imageUploadField() {
  const wrapper = el('label', '', 'صورة PNG أو JPEG أو WebP — حتى 5 ميجابايت'),
    input = el('input');
  input.type = 'file';
  input.name = 'image';
  input.accept = 'image/png,image/jpeg,image/webp';
  input.required = true;
  wrapper.append(input);
  return wrapper;
}
async function imagePayload(file) {
  if (!(file instanceof File) || file.size > 5000000)
    throw new Error('اختر صورة لا تتجاوز 5 ميجابايت.');
  const base64 = await new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result).split(',')[1]);
    reader.onerror = reject;
    reader.readAsDataURL(file);
  });
  return { attachment_mime: file.type, attachment_base64: base64 };
}
function surveyImageDialog(s) {
  dialog(
    'صورة الاستبيان',
    [
      imageUploadField(),
      field('سبب تغيير الصورة', 'reason', '', { tag: 'textarea', max: 500 }),
    ],
    async (f) =>
      api(`engagement/surveys/${s.id}/image`, {
        ...(await imagePayload(f.get('image'))),
        version: s.version,
        reason: f.get('reason'),
      }),
  );
}
async function surveyReport(id, filters = {}) {
  const query = new URLSearchParams(filters),
    data = await api(`engagement/surveys/${id}/results?` + query),
    nodes = [];
  nodes.push(
    el(
      'p',
      'modal-note',
      data.survey.anonymous
        ? 'نتائج مجهولة مجمعة فقط. لا تعرض هوية المشاركين ولا تفلتر إلى شرائح قد تكشفهم.'
        : 'المشاركون وافقوا على ربط الإجابة بالحساب.',
    ),
  );
  if (data.suppressed)
    nodes.push(
      el(
        'p',
        'info-strip',
        `حجبت النتائج حتى يكتمل حد الخصوصية: ${data.minimum} مشاركين على الأقل.`,
      ),
    );
  else {
    nodes.push(
      el(
        'p',
        '',
        `المستهدفون: ${data.targeted} · المشاركون: ${data.participants} · المشاهدات: ${data.viewers} · المسودات: ${data.incomplete}`,
      ),
    );
    for (const q of data.questions) {
      const box = el('section', 'question-card');
      if (q.suppressed) {
        box.append(
          el('h3', '', q.label),
          el(
            'p',
            'info-strip',
            'حجبت نتائج هذا السؤال لأن عدد الإجابات أقل من حد الخصوصية.',
          ),
        );
        nodes.push(box);
        continue;
      }
      box.append(
        el('h3', '', q.label),
        el('p', 'muted', 'إجابات: ' + q.answered),
      );
      if (q.average !== null)
        box.append(
          el('p', '', 'متوسط التقييم: ' + Number(q.average).toFixed(2)),
        );
      if (q.options.length)
        box.append(
          table(['الإجابة', 'العدد'], q.options, (o) => [
            o.label,
            count(o.count),
          ]),
        );
      for (const answer of q.texts) box.append(el('p', 'answer-text', answer));
      if (q.text_total > q.texts.length)
        box.append(
          el(
            'p',
            'muted',
            `تعرض عينة من ${q.texts.length} إجابات نصية؛ يشمل التصدير جميع الإجابات النصية ضمن التصفية.`,
          ),
        );
      nodes.push(box);
    }
    if (!data.survey.anonymous) {
      nodes.push(
        table(['المشارك', 'نوع الحساب', 'إجابته'], data.respondents, (r) => [
          r.name || r.subject,
          r.account_type === 'merchant' ? 'تاجر' : 'عميل',
          button('عرض', async () => {
            const answer = await api(
              `engagement/surveys/${id}/responses/${r.response_id}`,
            );
            dialog(
              'إجابة مرتبطة بالحساب',
              answer.questions.map((q) =>
                el(
                  'p',
                  'answer-text',
                  q.label + ': ' + answerLabel(q, answer.answers[q.id]),
                ),
              ),
              null,
            );
          }),
        ]),
      );
    }
  }
  const exportLink = el('a', 'text-link', 'تصدير النتائج CSV');
  exportLink.href = `/admin/api/engagement/surveys/${id}/export?` + query;
  nodes.push(exportLink);
  if (!data.survey.anonymous) {
    const filterBox = el('div', 'form-grid');
    filterBox.append(
      field('نوع الحساب', 'report_role', filters.role || '', {
        tag: 'select',
        items: [
          ['', 'الجميع'],
          ['merchant', 'تجار'],
          ['customer', 'عملاء'],
        ],
      }),
      field('الباقة', 'report_tier', filters.tier || '', {
        tag: 'select',
        items: [
          ['', 'كل الباقات'],
          ['basic', 'الأساسية'],
          ['silver', 'الفضية'],
          ['gold', 'الذهبية'],
        ],
      }),
      field('المنطقة', 'report_region', filters.region || '', {
        max: 160,
        required: false,
      }),
      field('النشاط', 'report_activity', filters.activity || '', {
        max: 160,
        required: false,
      }),
    );
    nodes.push(
      filterBox,
      button('تطبيق التصفية', () => {
        const f = new FormData($('#modal-form'));
        $('#modal').close();
        surveyReport(
          id,
          Object.fromEntries(
            ['role', 'tier', 'region', 'activity']
              .map((k) => [k, f.get('report_' + k)])
              .filter(([, v]) => v),
          ),
        );
      }),
    );
  }
  dialog('نتائج ' + data.survey.title, nodes, null);
}
function answerLabel(q, value) {
  if (value === undefined) return 'لم يجب';
  if (typeof value === 'boolean') return value ? 'نعم' : 'لا';
  if (Array.isArray(value))
    return value
      .map((v) => q.options.find((o) => o.id === v)?.label || v)
      .join('، ');
  return q.options.find((o) => o.id === value)?.label || String(value);
}
async function feedbackAdmin() {
  const data = await api('engagement/tickets?offset=' + state.offset),
    root = el('div');
  const counters = el('div', 'plan-features');
  for (const c of data.counts)
    counters.append(
      tag(
        `${{ suggestion: 'اقتراح', complaint: 'شكوى', note: 'ملاحظة' }[c.kind]} · ${feedbackStates[c.status]}: ${c.count}`,
      ),
    );
  root.append(
    counters,
    el(
      'p',
      'muted',
      `متوسط أول رد ظاهر للمستخدم: ${data.average_response_hours === null ? 'لا توجد ردود بعد' : Number(data.average_response_hours).toFixed(1) + ' ساعة'}`,
    ),
  );
  root.append(
    el(
      'p',
      'muted',
      `متوسط المعالجة للمشاركات المحسومة: ${data.average_resolution_hours == null ? 'لا توجد مشاركات محسومة بعد' : Number(data.average_resolution_hours).toFixed(1) + ' ساعة'}`,
    ),
  );
  const topics = el('div', 'plan-features');
  for (const entry of data.by_category || [])
    topics.append(tag(`${entry.category}: ${entry.count}`));
  for (const entry of data.by_account_type || [])
    topics.append(
      tag(
        `${entry.account_type === 'merchant' ? 'التجار' : 'العملاء'}: ${entry.count}`,
      ),
    );
  root.append(topics);
  root.append(
    table(
      ['المشاركة', 'صاحبها', 'الحالة', 'المسؤول', 'الإجراء'],
      data.items,
      (t) => [
        nameCell(t.title, t.category),
        t.anonymous ? 'مجهول' : t.account_name || t.subject,
        tag(feedbackStates[t.status]),
        t.assigned_to || 'غير مسندة',
        button('فتح ومتابعة', () => ticketDialog(t.id)),
      ],
    ),
    pagination(data),
  );
  return root;
}
async function ticketDialog(id) {
  const data = await api('engagement/tickets/' + id),
    operators = (await api('engagement/assignees')).items,
    nodes = [
      el(
        'p',
        'modal-note',
        data.anonymous ? 'مشاركة مجهولة؛ لا تعرض هوية صاحبها.' : data.subject,
      ),
      el('h3', '', data.title),
      el('p', 'answer-text', data.description),
    ];
  for (const a of data.attachments) {
    const img = el('img', 'receipt-preview');
    img.src = '/admin/api/engagement/attachments/' + a.id;
    img.alt = 'مرفق المشاركة بعد إزالة البيانات الوصفية';
    nodes.push(img);
  }
  for (const message of data.messages) {
    const card = el(
      'section',
      message.internal ? 'internal-note question-card' : 'question-card',
    );
    card.append(
      el(
        'strong',
        '',
        message.internal
          ? 'ملاحظة داخلية — لا تظهر للمستخدم'
          : message.author_type === 'admin'
            ? 'رد الإدارة'
            : 'توضيح المستخدم',
      ),
      el('p', 'answer-text', message.body),
    );
    nodes.push(card);
  }
  if (!permitted('feedback.manage')) {
    dialog('تفاصيل المشاركة', nodes, null);
    return;
  }
  nodes.push(
    field('الحالة', 'status', data.status, {
      tag: 'select',
      items: Object.entries(feedbackStates),
    }),
    field('المسؤول', 'assigned_to', data.assigned_to || '', {
      tag: 'select',
      required: false,
      items: [
        ['', 'غير مسندة'],
        ...operators.map((o) => [o.username, o.username]),
      ],
    }),
    field('رد أو ملاحظة', 'message', '', {
      tag: 'textarea',
      max: 4000,
      required: false,
    }),
    check('ملاحظة داخلية فقط — لا ترسل للمستخدم', 'internal', false),
    field('سبب الإجراء', 'reason', '', { tag: 'textarea', max: 500 }),
  );
  dialog('معالجة المشاركة', nodes, (f) =>
    api('engagement/tickets/' + id, {
      version: data.version,
      status: f.get('status'),
      assigned_to: f.get('assigned_to') || null,
      message: f.get('message'),
      internal: f.has('internal'),
      reason: f.get('reason'),
    }),
  );
}
async function engagementSettings() {
  const s = await api('engagement/settings'),
    root = el('div');
  root.append(
    el(
      'p',
      'info-strip',
      'فعّل القسم بعد ضبط مفتاح الخصوصية الدائم على خادم التطبيق. لا يوضع مفتاح الخصوصية في واجهة الأدمن. تزيل المنصة بيانات الموقع والوصفية من الصور، لكن المحتوى الظاهر الذي يكتبه أو يرفقه المستخدم قد يكشف هويته.',
    ),
  );
  root.append(
    el(
      'p',
      '',
      `القسم: ${s.enabled ? 'مفعل' : 'معطل'} · المرفقات: ${s.attachments_enabled ? 'مسموحة' : 'غير مسموحة'} · حد خصوصية النتائج المجهولة: ${s.privacy_min_responses}`,
    ),
  );
  if (permitted('engagement.configure')) {
    root.append(
      button('إعدادات المشاركة', () =>
        dialog(
          'الخصوصية والتشغيل',
          [
            check('تفعيل القسم', 'enabled', s.enabled),
            check(
              'السماح بمرفقات الصور',
              'attachments_enabled',
              s.attachments_enabled,
            ),
            check(
              'تنبيه الجمهور عند نشر استبيان باختيار الناشر',
              'survey_notifications_enabled',
              s.survey_notifications_enabled,
            ),
            check(
              'تنبيهات الاقتراحات والشكاوى',
              'feedback_notifications_enabled',
              s.feedback_notifications_enabled,
            ),
            field(
              'أقل عدد لإظهار النتائج المجهولة — لا يقل عن 5',
              'privacy_min_responses',
              s.privacy_min_responses,
              { type: 'number', min: 5, numberMax: 1000 },
            ),
            field('سبب الإعداد', 'reason', '', { tag: 'textarea', max: 500 }),
          ],
          (f) =>
            api('engagement/settings', {
              version: s.version,
              enabled: f.has('enabled'),
              attachments_enabled: f.has('attachments_enabled'),
              survey_notifications_enabled: f.has(
                'survey_notifications_enabled',
              ),
              feedback_notifications_enabled: f.has(
                'feedback_notifications_enabled',
              ),
              privacy_min_responses: Number(f.get('privacy_min_responses')),
              reason: f.get('reason'),
            }),
        ),
      ),
    );
    root.append(
      button('تحديث فهرس الحسابات الموثقة', () =>
        confirmAction(
          'مزامنة الجمهور',
          'ينقل الاسم والهاتف ونوع الحساب وتاريخ التسجيل الموثق من خدمة الهوية إلى فهرس المنصة الخاص. لا ينشئ علاقة مالية أو قيدًا.',
          'engagement/profiles-sync',
          {},
        ),
      ),
    );
    root.append(
      button('تحديد نشاط أو منطقة حساب', () =>
        dialog(
          'بيانات الاستهداف',
          [
            field('معرف الحساب الموثق', 'subject', '', { max: 200 }),
            field('نوع الحساب', 'account_type', 'merchant', {
              tag: 'select',
              items: [
                ['merchant', 'تاجر'],
                ['customer', 'عميل'],
              ],
            }),
            field('النشاط — اختياري', 'activity', '', {
              max: 160,
              required: false,
            }),
            field('المنطقة — اختياري', 'region', '', {
              max: 160,
              required: false,
            }),
            field('سبب التحديث', 'reason', '', { tag: 'textarea', max: 500 }),
          ],
          (f) => api('engagement/segments', Object.fromEntries(f.entries())),
        ),
      ),
    );
  }
  return root;
}
