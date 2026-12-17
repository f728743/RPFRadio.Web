#!/bin/bash
set -eu
cd "$(dirname "$0")"
exec /usr/bin/python3 -B -c '
import sys
sys.path.insert(0,"bin")
from timeweb import package, deploy
rev, files = package()
print("rpfradio.ru · Резервная копия MySQL → замена игрового каталога → обновление сайта → проверка HTTPS")
print("Версия",rev)
deploy(dict(action="update", rev=rev, files=files), refresh_catalog=True)
'
