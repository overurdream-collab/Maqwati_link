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

async function overview() {
  const [data, services, stores] = await Promise.all([
    api('overview'),
    api('services'),
    api('stores?offset=0'),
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
  root.append(stats);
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
            ? [
                button('تفعيل باقة', () =>
                  assignDialog(row.subject, row.display_name),
                ),
              ]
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
async function assignDialog(merchantId, name) {
  try {
    const plans = (await api('plans')).items.filter((p) => p.enabled);
    if (!plans.length) {
      toast('أنشئ باقة مفعلة أولًا من قسم الباقات.');
      navigate('plans');
      return;
    }
    dialog(
      'تفعيل باقة — ' + (name || merchantId),
      [
        el(
          'p',
          'modal-note',
          'التفعيل إداري ولا يسجل دفعة مالية. تُحفظ نسخة إعدادات الباقة، وتبدأ مدتها من وقت التأكيد.',
        ),
        field('الباقة', 'plan_id', plans[0].id, {
          tag: 'select',
          items: plans.map((p) => [
            p.id,
            `${p.name} · ${money(p.price)} ${p.currency} · ${count(p.duration_days)} يوم`,
          ]),
        }),
        field('سبب التفعيل أو التجديد', 'reason', '', {
          tag: 'textarea',
          max: 500,
        }),
      ],
      (form) =>
        api(`subscriptions/${encodeURIComponent(merchantId)}/assign`, {
          plan_id: form.get('plan_id'),
          reason: form.get('reason'),
        }),
      'تفعيل الباقة',
    );
  } catch (failure) {
    toast(failure.message);
  }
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
      : ['التاجر', 'نوع القيد', 'المبلغ', 'العملة', 'التاريخ'];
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
        'حدد السعر والمدة والخدمات، ثم فعّلها للتجار من قسم التجار.',
      ),
    );
  const cards = el('div', 'cards-grid');
  for (const item of data.items) {
    const card = el('article', 'panel plan-card'),
      head = el('div', 'panel-head');
    head.append(
      el('h2', '', item.name),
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
        button('تعديل الباقة', () => planDialog(item)),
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
    field('السعر', 'price', plan?.price || '0', { dir: 'ltr', max: 21 }),
    field('العملة', 'currency', plan?.currency || 'YER', {
      tag: 'select',
      items: [
        ['YER', 'ريال يمني'],
        ['SAR', 'ريال سعودي'],
        ['USD', 'دولار أمريكي'],
      ],
    }),
    field('المدة بالأيام', 'duration_days', plan?.duration_days || '30', {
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
      check('متاحة للتفعيل', 'enabled', plan?.enabled ?? true),
      field('سبب الإنشاء أو التعديل', 'reason', '', {
        tag: 'textarea',
        max: 500,
      }),
    ],
    (form) =>
      api('plans' + (plan ? '/' + plan.id : ''), {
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
            button('تجديد / تغيير', () =>
              assignDialog(row.merchant_id, row.verified_display_name),
            ),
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
    ...(page === 'plans'
      ? [button('+ باقة جديدة', () => planDialog(), 'primary')]
      : []),
  );
  $('#content').replaceChildren(el('div', 'loading'));
  $('#content').setAttribute('aria-busy', 'true');
  $('#page-error').hidden = true;
  $('#refresh').disabled = true;
  try {
    const view =
      page === 'overview'
        ? await overview()
        : page === 'merchants'
          ? await accounts('merchant')
          : page === 'customers'
            ? await accounts('customer')
            : page === 'stores'
              ? await stores()
              : page === 'studio'
                ? await studio()
                : page === 'plans'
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
  $('#admin-name').textContent = session.username;
  $('#environment-label').textContent =
    session.environmentLabel || 'مساحة إدارة خاصة';
  $('#login').hidden = true;
  $('#workspace').hidden = false;
  state.page = Object.hasOwn(sections, location.hash.slice(1))
    ? location.hash.slice(1)
    : 'overview';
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
