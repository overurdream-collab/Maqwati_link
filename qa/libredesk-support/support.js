const form = document.querySelector('form');
const message = document.querySelector('#message');
const statusEl = document.querySelector('#status');
const messages = document.querySelector('#messages');
const refresh = document.querySelector('#refresh');
const send = document.querySelector('#send');
let session;
function render(data) {
  statusEl.textContent = String(data.status).toLowerCase() === 'resolved'
    ? 'أُغلق البلاغ' : 'وصل بلاغك إلى فريق الدعم';
  messages.replaceChildren(...data.messages.map(({text, author}) => {
    const item = document.createElement('li');
    item.textContent = (author === 'agent' ? 'الدعم: ' : '') + text;
    return item;
  }));
}
form.addEventListener('submit', async event => {
  event.preventDefault();
  if (send.disabled || session || !message.value.trim()) return;
  send.disabled = true;
  try {
    const r = await fetch('/ticket', {
      method: 'POST', credentials: 'omit', headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({message: message.value.trim()}),
    });
    if (!r.ok) throw Error();
    const data = await r.json();
    session = {id: data.id, token: data.token};
    form.hidden = true;
    message.value = '';
    refresh.hidden = false;
    render(data);
  } catch {
    statusEl.textContent = 'تعذر تأكيد الإرسال. لن نعيد الإرسال تلقائيًا لتفادي التكرار.';
  }
});
refresh.addEventListener('click', async () => {
  if (!session || refresh.disabled) return;
  refresh.disabled = true;
  try {
    const r = await fetch('/ticket/' + session.id, {
      credentials: 'omit', headers: {Authorization: 'Bearer ' + session.token},
    });
    if (!r.ok) throw Error();
    render(await r.json());
  } catch {
    statusEl.textContent = 'تعذر تحديث المحادثة.';
  } finally {
    refresh.disabled = false;
  }
});
