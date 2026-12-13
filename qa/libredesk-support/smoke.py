"""Local acceptance against a disposable, configured LibreDesk v2.10.0."""
import http.cookiejar
import json
import os
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path
from playwright.sync_api import sync_playwright, expect

LD = 'http://127.0.0.1:39218'
PILOT = 'http://127.0.0.1:39219'
jar = http.cookiejar.CookieJar()
agent = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))


def request(path, method='GET', data=None):
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json'}
    if method != 'GET':
        csrf = next((c.value for c in jar if c.name == 'csrf_token'), None)
        if csrf:
            headers['X-CSRFTOKEN'] = csrf
    req = urllib.request.Request(
        LD + path, json.dumps(data).encode() if data is not None else None,
        headers=headers, method=method,
    )
    with agent.open(req, timeout=5) as res:
        return json.load(res)


def main():
    password = Path(os.environ['SUPPORT_TEST_AGENT_PASSWORD_FILE']).read_text().strip()
    request('/api/v1/auth/login', 'POST', {'email': 'System', 'password': password})
    palette = {'colors': {'primary': '#184faa'}, 'logo_url': '',
               'launcher': {'logo_url': '', 'color': '#184faa'},
               'home_screen': {'header_text_color': 'black', 'fade_background': False,
                               'background': {'type': 'solid', 'color': '#ffffff'}}}
    inbox = request('/api/v1/inboxes', 'POST', {
        'name': f'مقوتي تجربة معزولة {time.time_ns()}',
        'channel': 'livechat', 'enabled': True,
        'from': 'Maqwati QA <support@fixture.invalid>',
        'config': {'brand_name': 'مقوتي', 'website_url': LD, 'theme': 'light',
                   'branding': {'light': palette, 'dark': palette},
                   'launcher': {'position': 'right', 'spacing': {'side': 20, 'bottom': 20}},
                   'session_duration': '4h', 'visitors': {'allow_start_conversation': True},
                   'users': {'allow_start_conversation': True}},
    })['data']['uuid']
    with subprocess.Popen(
        ['node', str(Path(__file__).with_name('server.mjs'))],
        env={**os.environ, 'SUPPORT_FIXTURE_INBOX': inbox},
    ) as local:
        try:
            for _ in range(40):
                try:
                    urllib.request.urlopen(PILOT + '/support', timeout=1).close()
                    break
                except urllib.error.URLError:
                    time.sleep(.15)
            else:
                raise AssertionError('support pilot not ready')
            browser_test()
        finally:
            local.terminate()


def browser_test():
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.environ.get('SUPPORT_TEST_CHROMIUM'), args=['--no-sandbox'])
        page = browser.new_page(viewport={'width': 390, 'height': 780})
        page.route('**/*', lambda r: r.continue_()
                   if r.request.url.startswith(PILOT + '/') else r.abort())
        seen = []
        page.on('request', lambda r: seen.append(r.url))
        page.goto(PILOT + '/support')
        assert page.locator('html').get_attribute('dir') == 'rtl'
        assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
        complaint = 'بلاغ اختبار: لم يصلني إشعار قبول الارتباط.'
        page.get_by_label('بماذا نساعدك؟').fill(complaint)
        with page.expect_response(lambda r: r.url == PILOT + '/ticket') as rsp:
            page.get_by_role('button', name='إرسال البلاغ').click()
        posted = rsp.value
        assert posted.status == 201, posted.status
        assert set(posted.request.post_data_json) == {'message'}
        expect(page.get_by_role('status')).to_have_text('وصل بلاغك إلى فريق الدعم')
        path = '/api/v1/conversations/' + posted.json()['id']
        assert complaint in json.dumps(request(path + '/messages'), ensure_ascii=False)
        reply = 'رد الدعم التجريبي: وصل البلاغ وسنراجعه.'
        for text, private in [(reply, False), ('ملاحظة خاصة لا تعرض للزائر', True)]:
            request(path + '/messages', 'POST', {
                'message': text, 'sender_type': 'agent', 'private': private,
            })
        request(path + '/status', 'PUT', {'status': 'Resolved'})
        with page.expect_response(lambda r: '/ticket/' in r.url) as refreshed:
            page.get_by_role('button', name='تحديث المحادثة').click()
        assert refreshed.value.status == 200
        assert 'ملاحظة خاصة' not in refreshed.value.text()
        expect(page.get_by_text(reply, exact=False)).to_be_visible()
        expect(page.get_by_role('status')).to_have_text('أُغلق البلاغ')
        anonymous = browser.new_context()
        assert anonymous.request.get(PILOT + '/ticket/' + posted.json()['id']).status == 401
        assert anonymous.request.get(PILOT + '/api/v1/agents/me').status == 404
        assert all(u.startswith(PILOT + '/') for u in seen)
        browser.close()
        print('PASS: Arabic RTL at 390px; real ticket → agent reply → resolved; '
              'private note hidden; unauthenticated reads denied; no external browser request')


if __name__ == '__main__':
    main()
