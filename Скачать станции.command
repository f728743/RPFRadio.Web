#!/bin/bash
set -eu
cd "$(dirname "$0")"
echo 'Скачивание всех проверок из MySQL. Пароль SSH вводите только в Терминале.'
exec /usr/bin/python3 -B bin/download_stations.py
