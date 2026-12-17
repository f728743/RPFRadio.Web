"""Read a consistent snapshot over SSH. Password entry belongs to the SSH client."""
import datetime
import json
import os
import subprocess
from station_backup import publish, ROOT
from timeweb import REMOTE

PHP = r'''<?php
ini_set('display_errors','0');
try {
    $c = require '.rpf/config.local.php';
    $db = new PDO($c['dsn'],$c['user'],$c['password'],[
        PDO::ATTR_ERRMODE=>PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE=>PDO::FETCH_ASSOC,
        PDO::MYSQL_ATTR_USE_BUFFERED_QUERY=>false
    ]);
    $db->exec('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ');
    $db->exec('SET TRANSACTION READ ONLY');
    $db->beginTransaction();
    $counts = $db->query('SELECT COUNT(*),SUM(ios_playable) FROM rpf_streams')->fetch(PDO::FETCH_NUM);
    echo json_encode(array_map('intval',$counts)), "\n";
    $rows = $db->query('SELECT * FROM rpf_streams ORDER BY stationuuid');
    echo "[\n";
    $separator = '';
    foreach ($rows as $row) {
        $row['attempts'] = json_decode($row['attempts'],true,16,JSON_THROW_ON_ERROR);
        $row['ios_playable'] = (bool)$row['ios_playable'];
        $row['checked_at'] = (int)$row['checked_at'];
        echo $separator,json_encode($row,JSON_THROW_ON_ERROR|JSON_UNESCAPED_UNICODE|JSON_UNESCAPED_SLASHES);
        $separator = ",\n";
    }
    $db->commit();
    echo "\n]\n";
} catch (Throwable $e) { fwrite(STDERR,"Read failed\n"); exit(1); }
'''
COMMAND = '''set -eu; cd "$HOME/Sim-Radio"
for php in php8.2 php82 /opt/php82/bin/php php; do
    if "$php" -r 'exit(PHP_VERSION_ID>=80200 && extension_loaded("pdo_mysql") ? 0 : 1);' 2>/dev/null; then
        exec "$php" -d display_errors=0
    fi
done
exit 1'''


def download(ssh=None):
    os.umask(0o077)
    folder = ROOT/'Backups'/datetime.datetime.now().strftime('mysql-%Y%m%d-%H%M%S')
    folder.mkdir(parents=True)
    path = folder/'stations.json.part'
    command = (ssh or ['ssh','-C','-o','StrictHostKeyChecking=yes','-o','ConnectTimeout=15']) + ['-T',REMOTE,COMMAND]
    with subprocess.Popen(command,stdin=subprocess.PIPE,stdout=subprocess.PIPE) as process:
        process.stdin.write(PHP.encode())
        process.stdin.close()
        header = process.stdout.readline()
        with path.open('xb') as out:
            while chunk := process.stdout.read(1024*256):
                out.write(chunk)
        if process.wait():
            raise SystemExit('SSH или чтение MySQL завершилось ошибкой. Предыдущие копии сохранены.')
    counts = tuple(json.loads(header))
    if not counts[0]:
        raise SystemExit('Пустой каталог. Копия не создана.')
    publish(path, counts)


if __name__ == '__main__':
    download()
