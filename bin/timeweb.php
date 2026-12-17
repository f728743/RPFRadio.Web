<?php
declare(strict_types=1);
if (PHP_SAPI !== 'cli') exit(1);
umask(0077);
ini_set('display_errors','0');
ini_set('log_errors','0');
set_error_handler(static function(int $n,string $message) {
    throw new RuntimeException('Filesystem or runtime error');
});
function stopRun(string $message): never {
    fwrite(STDERR,$message."\n");
    exit(1);
}
function putNew(string $name,string $data,int $mode=0600): void {
    $out=fopen($name,'xb');
    if (fwrite($out,$data)!==strlen($data) || !fflush($out)) stopRun('Недостаточно места.');
    fclose($out);
    chmod($name,$mode);
}
function stageFiles(array $files,string $dir): void {
    foreach (['public_html/index.html','public_html/api.php','public_html/.htaccess',
              'src/catalog.php','database/schema.sql','database/games.json','database/series.json'] as $required) {
        if (!isset($files[$required])) stopRun('Неполный релиз.');
    }
    foreach ($files as $name=>$body) {
        if (!preg_match('~^(?:(?:public_html|src)/(?:[a-zA-Z0-9_-]+/)*(?:[a-zA-Z0-9_-][a-zA-Z0-9_.-]*|\.htaccess)|database/(?:schema.sql|games.json|series.json))$~D',$name)) {
            stopRun('Недопустимый путь релиза.');
        }
        $bytes=base64_decode($body,true);
        if ($bytes===false) stopRun('Повреждён файл.');
        if (str_ends_with($name,'.php')) token_get_all($bytes,TOKEN_PARSE);
        $path=$dir.'/'.$name;
        if (!is_dir(dirname($path))) mkdir(dirname($path),0700,true);
        putNew($path,$bytes);
    }
}
function connectTo(array $config): PDO {
    return new PDO($config['dsn'],$config['user'],$config['password'],[
        PDO::ATTR_ERRMODE=>PDO::ERRMODE_EXCEPTION,PDO::ATTR_DEFAULT_FETCH_MODE=>PDO::FETCH_ASSOC,
        PDO::ATTR_EMULATE_PREPARES=>false
    ]);
}
function catalogTables(PDO $db): array {
    $tables = ['rpf_games','rpf_streams'];
    if (in_array('rpf_series',$db->query('SHOW TABLES')->fetchAll(PDO::FETCH_COLUMN),true)) $tables[] = 'rpf_series';
    return $tables;
}
function backupTables(PDO $db,string $path,bool $clear): void {
    // InnoDB locking reads keep a concurrent import out of the deletion window.
    $db->exec('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ');
    if ($clear && !$db->query('SELECT COUNT(*) FROM rpf_streams')->fetchColumn()) stopRun('Таблица уже пуста.');
    $db->beginTransaction();
    $file=fopen($path.'.part','xb');
    $db->setAttribute(PDO::MYSQL_ATTR_USE_BUFFERED_QUERY,false);
    $counts=[];
    foreach (catalogTables($db) as $table) {
        $rows=$db->query("SELECT * FROM $table".($clear?' FOR UPDATE':''));
        $counts[$table]=0;
        foreach ($rows as $row) {
            $line=json_encode([$table,$row],JSON_THROW_ON_ERROR|JSON_UNESCAPED_UNICODE)."\n";
            if (fwrite($file,$line)!==strlen($line)) throw new RuntimeException();
            $counts[$table]++;
        }
        $rows->closeCursor();
    }
    if (!fflush($file) || !fsync($file) || !fclose($file)) throw new RuntimeException();
    rename($path.'.part',$path);
    echo 'Копия в Sim-Radio/'.$path.' — '.json_encode($counts)."\n";
    if ($clear && $db->exec('DELETE FROM rpf_streams')!==$counts['rpf_streams']) throw new RuntimeException();
    $db->commit();
    if ($clear) echo "Результаты проверок очищены. Игровые станции сохранены.\n";
}
function swapSite(string $next,string $old): void {
    if (!is_dir($next) || is_link($next) || file_exists($old)) stopRun('Ошибка подготовки каталогов.');
    rename('public_html',$old);
    try {
        rename($next,'public_html');
    } catch (Throwable $e) {
        rename($old,'public_html');
        throw $e;
    }
    echo "Сайт переключён. Предыдущая папка сохранена в Sim-Radio/$old\n";
}
function runRelease(array $in): void {
    $action=$in['action'];
    if (!is_dir('public_html') || is_link('public_html') || is_link('.rpf')) stopRun('Проверьте корень сайта.');
    foreach (['.rpf','.rpf/history','.rpf/releases','.rpf/backups'] as $dir) {
        if (!is_dir($dir)) mkdir($dir,0700);
    }
    $lock=fopen('.rpf/lock','c');
    if (!flock($lock,LOCK_EX|LOCK_NB)) stopRun('На сервере уже выполняется операция.');
    if (!in_array($action,['first','update','rollback','init','status','backup','clear','restore','seed'],true)) stopRun('Неверное действие.');
    $id=gmdate('Ymd-His').'-'.substr(microtime(),2,6).'-'.bin2hex(random_bytes(5));
    $old='.rpf/history/'.$id;
    $version='public_html/rpf-version.txt';
    $current=is_file($version)?trim(file_get_contents($version)):'';
    if ($action==='rollback') {
        if (isset($in['expected']) && $current!==$in['expected']) stopRun('Версия изменилась. Автооткат остановлен.');
        $history=glob('.rpf/history/*',GLOB_ONLYDIR);
        if (!$history) stopRun('Нет предыдущей публикации.');
        swapSite(end($history),$old);
        return;
    }
    if ($action==='first' && $current!=='') stopRun('RPF уже установлен. Выберите обновление.');
    if ($action==='update' && $current==='') stopRun('Сначала нужна первая публикация.');
    $configPath='.rpf/config.local.php';
    $newConfig=!is_file($configPath);
    if ($newConfig) {
        if ($action!=='init' || !isset($in['config'])) stopRun('Сначала запустите «База.command» и настройте подключение.');
        $c=$in['config'];
        if (!preg_match('/^[a-zA-Z0-9.-]+$/D',$c['host']) || !preg_match('/^[a-zA-Z0-9_-]+$/D',$c['name'])
            || strlen($c['token'])<32) stopRun('Проверьте параметры подключения.');
        $config=['dsn'=>"mysql:host={$c['host']};dbname={$c['name']};charset=utf8mb4",
                 'user'=>$c['user'],'password'=>$c['password'],'token'=>$c['token']];
    } else {
        if (isset($in['config'])) stopRun('Настройки уже существуют. Повторите без ввода новых настроек.');
        $config=require $configPath;
    }
    $db=connectTo($config);
    if ($action==='backup' || $action==='clear') {
        backupTables($db,'.rpf/backups/'.$id.($action==='clear'?'-clear':'').'.jsonl',$action==='clear');
        return;
    }
    if ($action==='restore') {
        $copies=glob('.rpf/backups/*-clear.jsonl');
        if (!$copies) stopRun('Не найдена копия перед очисткой.');
        $file=end($copies);
        $db->exec('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ');
        $db->beginTransaction();
        if ($db->query('SELECT stationuuid FROM rpf_streams LIMIT 1 FOR UPDATE')->fetchColumn()!==false) {
            stopRun('Таблица не пуста. Восстановление отменено.');
        }
        $columns='stationuuid,name,url,url_resolved,tested_url,favicon,country,language,tags,ios_playable,check_status,attempts,checked_at';
        $stmt=$db->prepare("INSERT INTO rpf_streams ($columns) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)");
        $count=0;
        $input=fopen($file,'rb');
        while (($line=fgets($input))!==false) {
            [$table,$row]=json_decode($line,true,32,JSON_THROW_ON_ERROR);
            if ($table!=='rpf_streams') continue;
            $stmt->execute(array_map(fn($field)=>$row[$field],explode(',',$columns)));
            $count++;
        }
        if (!feof($input) || !$count) throw new RuntimeException();
        $db->commit();
        echo "Восстановлено из $file — $count интернет-станций.\n";
        return;
    }
    if ($action==='status') {
        foreach (catalogTables($db) as $table) echo $table.' — '.$db->query("SELECT COUNT(*) FROM $table")->fetchColumn()."\n";
        echo 'Доступны iOS — '.$db->query('SELECT COUNT(*) FROM rpf_streams WHERE ios_playable=1')->fetchColumn()."\n";
        return;
    }
    $release='.rpf/releases/'.$id;
    stageFiles($in['files'],$release);
    require $release.'/src/catalog.php';
    if ($action==='init') {
        if ($newConfig) {
            if ($db->query('SHOW TABLES')->fetchColumn()!==false) stopRun('Для первой установки нужна пустая отдельная база.');
            putNew($configPath.'.'.$id,"<?php\nreturn ".var_export($config,true).";\n");
            rename($configPath.'.'.$id,$configPath);
        }
    }
    if ($action==='init' || $action==='seed') {
        foreach (explode(';',file_get_contents($release.'/database/schema.sql')) as $sql) {
            if (trim($sql)!=='') $db->exec($sql);
        }
        if ($action==='seed' || !$newConfig) backupTables($db,'.rpf/backups/'.$id.'.jsonl',false);
        $count=seedCatalog($db,$release.'/database');
        echo 'Обработано игровых станций — '.$count."\n";
        return;
    }
    if (!in_array($action,['first','update'],true) || !preg_match('/^[a-f0-9]{40}$/D',$in['rev'])) stopRun('Неизвестная операция.');
    search($db,'rock','all',1,2);
    if (!$db->query('SELECT COUNT(*) FROM rpf_games')->fetchColumn()) stopRun('Загрузите игровые станции.');
    putNew($release.'/config.local.php',"<?php return require dirname(__DIR__,2).'/config.local.php';\n");
    $next='.rpf/next-'.$id;
    mkdir($next,0700);
    chmod($next,0755);
    foreach ($in['files'] as $name=>$_) {
        if (!str_starts_with($name,'public_html/')) continue;
        $path=$next.'/'.substr($name,12);
        if (!is_dir(dirname($path))) {
            mkdir(dirname($path),0755,true);
            for ($d=dirname($path);$d!==$next;$d=dirname($d)) chmod($d,0755);
        }
        $contents=$name==='public_html/api.php'
            ? "<?php require dirname(__DIR__).'/$release/public_html/api.php';\n"
            : file_get_contents($release.'/'.$name);
        putNew($path,$contents,0644);
    }
    putNew($next.'/rpf-version.txt',$in['rev']."\n",0644);
    if (is_dir('public_html/.well-known')) {
        exec('cp -a public_html/.well-known '.escapeshellarg($next.'/'),$unused,$code);
        if ($code!==0) stopRun('Не удалось сохранить .well-known.');
    }
    swapSite($next,$old);
}
try {
    runRelease(json_decode(stream_get_contents(STDIN),true,32,JSON_THROW_ON_ERROR));
} catch (Throwable $e) {
    if ($e instanceof PDOException && (int)($e->errorInfo[1] ?? $e->getCode()) === 1045) {
        stopRun('MySQL отклонил вход (1045). Проверьте полное имя базы и пароль именно этой базы в панели Timeweb. SSH уже подключён.');
    }
    stopRun('Операция прервана. Проверьте права, место, настройки PHP и доступ MySQL. Код '.(int)$e->getCode());
}
