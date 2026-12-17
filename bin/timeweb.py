"""Interactive Timeweb deployment. No credentials in argv, files or Git."""
import base64
import getpass
import json
import secrets
import shlex
import subprocess
import sys
import tempfile
import urllib.request
import urllib.error
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REMOTE = 'cx10577@vh454.timeweb.ru'
SITE = 'https://rpfradio.ru'
PATHS = ['public_html', 'src', 'database/schema.sql', 'database/games.json', 'database/series.json', 'bin/timeweb.php', 'bin/timeweb.py']
ACTIONS = {
    'site': [('plan','Проверить состав локальной публикации без SSH'),
             ('first','Первая публикация вместо SimRadio'),
             ('update','Обновить только файлы RPF Radio'),
             ('rollback','Вернуть предыдущую папку сайта без изменения базы')],
    'db': [('init','Настроить подключение и создать таблицы RPF Radio'),
           ('status','Показать число станций'),
           ('backup','Сохранить таблицы RPF в резервную копию'),
           ('seed','Заменить игровой каталог из файлов после резервного копирования'),
           ('clear','Очистить только результаты интернет-радио после резервирования'),
           ('restore','Вернуть интернет-станции из последней копии перед очисткой в пустую таблицу'),
           ('verify','Проверить токен импорта по HTTPS без записи в базу')]
}


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT)


def package():
    if git('status','--porcelain','--untracked-files=all','--',*PATHS):
        raise SystemExit('Сначала сохраните в Git изменения сайта, базы и скриптов.')
    rev = git('rev-parse','HEAD').decode().strip()
    files = {}
    for entry in git('ls-tree','-rz',rev,'--',*PATHS).split(b'\0'):
        if not entry:
            continue
        meta, raw = entry.split(b'\t',1)
        path = raw.decode()
        if path.startswith('bin/'):
            continue
        if not meta.startswith((b'100644 ',b'100755 ')) or any(
                (part.startswith('.') and part != '.htaccess') or part.startswith('config.local')
                for part in Path(path).parts):
            raise SystemExit('Проверьте файл '+path)
        files[path] = base64.b64encode(git('show',rev+':'+path)).decode()
    return rev, files


def health(rev):
    for path in ['/rpf-version.txt','/','/api/search?q=rock&limit=2','/api/search?q=GTA%20V&limit=1']:
        with urllib.request.urlopen(SITE+path, timeout=15) as response:
            if response.url != SITE+path or response.status != 200:
                raise ValueError()
            data = response.read(500000)
            if path.endswith('.txt') and data.decode().strip() != rev:
                raise ValueError()
            if path == '/' and b'RPF Radio' not in data:
                raise ValueError()
            if path.startswith('/api'):
                body = json.loads(data)
                if body.get('success') is not True or not all(isinstance(body.get(k),list) for k in ('real_radio','game_radio','rpf_radio')):
                    raise ValueError()
                if 'GTA%20V' in path:
                    series, = body['rpf_radio']
                    if (series['id'] != 'gta5' or len(series['stations']) != 26
                            or series['url'] != 'https://media.githubusercontent.com/media/maxerohingta/file_list_5/refs/heads/main/rpf_radio.json'):
                        raise ValueError()


def confirm(question):
    while True:
        answer = input(question + ' [y/n] ').strip().lower()
        if answer in ('y', 'n', ''):
            return answer == 'y'
        print('Введите y или n.')


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def verify_import():
    token = getpass.getpass('Токен импортёра без Bearer (скрыт) ').strip()
    if len(token)<32 or not token.isascii() or not token.isprintable() or ' ' in token:
        raise SystemExit('Проверьте длину и формат токена. Вставьте только сам ключ.')
    # An empty batch cannot create records, including on earlier releases.
    request = urllib.request.Request(SITE+'/api/import', data=b'[]', headers={
        'Content-Type':'application/json', 'Authorization':'Bearer '+token, 'X-RPF-Check':'1'})
    try:
        with urllib.request.build_opener(NoRedirect()).open(request,timeout=15) as response:
            result = json.loads(response.read(4096))
            if isinstance(result,dict) and result.get('authorized') is True:
                print('Токен принят. Авторизация работает. Записи в базу не было.')
                return
    except urllib.error.HTTPError as error:
        body = error.read(4096)
        if error.code == 401 and b'Authorization header missing' in body:
            raise SystemExit('PHP не получил заголовок Authorization. Проверьте настройки веб-сервера.')
        if error.code == 401:
            raise SystemExit('HTTP 401. Проверьте токен и убедитесь, что опубликована версия с проверкой заголовка.')
        raise SystemExit(f'HTTP {error.code}. Проверьте, опубликована ли новая версия API.')
    except (OSError,ValueError):
        raise SystemExit('Не удалось получить ответ API. Проверьте соединение и публикацию.')
    raise SystemExit('Сервер не подтвердил авторизацию.')


def main(menu):
    choices = ACTIONS[menu]
    print('RPF Radio · rpfradio.ru · Sim-Radio/public_html')
    for i, (_, label) in enumerate(choices,1):
        print(i, label)
    choice = input('Номер действия или Enter для отмены → ').strip()
    if choice not in [str(i) for i in range(1,len(choices)+1)]:
        return
    action,label = choices[int(choice)-1]
    if action == 'verify':
        return verify_import()
    rev, files = package()
    print('Git',rev[:12])
    if action in ('first','update','plan'):
        print('Файлы релиза', *sorted(files), sep='\n  ')
        print('SQL и данные каталога остаются вне public_html. Записи в БД не меняются.')
    if action == 'plan':
        return
    payload = {'action':action,'rev':rev}
    if action in ('first','update','init','seed','status','backup','clear','restore'):
        payload['files'] = files
    if action == 'init':
        print('Используйте отдельную пустую базу, созданную в панели Timeweb. Повторный запуск сохраняет настройки.')
        if confirm('Ввести настройки для новой установки?'):
            host = input('Хост MySQL [localhost] ').strip() or 'localhost'
            name = input('Полное название пустой базы из панели Timeweb (с префиксом) ').strip()
            print('Имя пользователя MySQL совпадает с названием базы и подставлено автоматически.')
            config = {'host':host, 'name':name, 'user':name,
                      'password':getpass.getpass('Пароль MySQL (скрыт) '),
                      'token':getpass.getpass('Токен импортёра из менеджера паролей, минимум 32 символа (скрыт) ')}
            if not all(config.values()) or len(config['token']) < 32 or not config['token'].isascii() or any(c.isspace() for c in config['token']):
                raise SystemExit('Нужны все поля и ASCII-токен без пробелов длиной от 32 символов.')
            payload['config'] = config
    if action == 'clear':
        print('Остановите импортёр. Удалятся ВСЕ проверки RPF, включая рабочие станции. База SimRadio не затрагивается.')
    if action not in ('status','backup'):
        print(label)
        if action == 'clear':
            approved = input('Для подтверждения введите «ОЧИСТИТЬ RPF» → ').strip() == 'ОЧИСТИТЬ RPF'
        else:
            approved = confirm('Продолжить?')
        if not approved:
            print('Отменено.')
            return
    deploy(payload)


def deploy(payload, refresh_catalog=False):
    action, rev = payload['action'], payload['rev']
    # SSH multiplexing keeps the password prompt separate from JSON on stdin.
    with tempfile.TemporaryDirectory(prefix='rpf-',dir='/tmp') as tmp:
        ssh = ['ssh','-o','StrictHostKeyChecking=yes','-o','ConnectTimeout=12','-S',tmp+'/s']
        subprocess.run(ssh+['-M','-fN',REMOTE],check=True)
        try:
            def remote(cmd,data):
                return subprocess.run(ssh+['-o','BatchMode=yes',REMOTE,cmd],input=data,check=True)
            def invoke(params):
                nonce = secrets.token_hex(12)
                worker = '.rpf-worker-'+nonce+'.php'
                cmd = ('set -eu; cd "$HOME/Sim-Radio"; test -d public_html; umask 077; '
                       'set -C; cat > '+worker)
                remote(cmd,git('show',rev+':bin/timeweb.php'))
                cmd = ('set -eu; cd "$HOME/Sim-Radio"; umask 077; '
                       'trap "rm -f '+worker+'" EXIT; '
                       'for php in php8.2 php82 /opt/php82/bin/php php; do '
                       'if "$php" -r '+shlex.quote('exit(PHP_VERSION_ID>=80200 && extension_loaded("pdo_mysql") && extension_loaded("mbstring") ? 0 : 1);')+
                       ' 2>/dev/null; then "$php" -d display_errors=0 '+worker+'; exit 0; fi; done; '
                       'echo "Требуется PHP CLI 8.2+ с pdo_mysql и mbstring" >&2; exit 1')
                remote(cmd,json.dumps(params,ensure_ascii=False).encode())
            if refresh_catalog:
                from download_stations import download
                print('Скачиваю все проверки MySQL и проверяю восстановление…', flush=True)
                download(ssh+['-o','BatchMode=yes'])
                print('Обновляю только игровой каталог…', flush=True)
                invoke(dict(payload,action='seed'))
            invoke(payload)
            if action in ('first','update'):
                try:
                    health(rev)
                except (Exception, KeyboardInterrupt):
                    print('Проверка HTTPS не пройдена. Возвращаю предыдущий сайт…',flush=True)
                    invoke({'action':'rollback','expected':rev})
                    raise SystemExit('Публикация отменена. Проверьте домен, кеш и настройки PHP.')
                print('Проверены версия, главная и API на',SITE)
        finally:
            subprocess.run(ssh+['-O','exit',REMOTE],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)


if __name__ == '__main__':
    try:
        main(sys.argv[1])
    except (KeyboardInterrupt,EOFError):
        sys.exit('Прервано. Если подключение уже началось, проверьте состояние сайта.')
    except (subprocess.CalledProcessError,OSError):
        sys.exit('Команда не завершена. Проверьте сообщение выше и состояние сервера перед повтором.')
