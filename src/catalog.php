<?php
declare(strict_types=1);

function database(): PDO {
    if (in_array(PHP_SAPI,['cli','cli-server'],true) && getenv('RPF_PREVIEW')==='1') {
        return new PDO('sqlite:'.dirname(__DIR__).'/database/catalog.sqlite',null,null,[
            PDO::ATTR_DEFAULT_FETCH_MODE=>PDO::FETCH_ASSOC
        ]);
    }
    $config = require dirname(__DIR__).'/config.local.php';
    return new PDO($config['dsn'], $config['user'], $config['password'], [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        PDO::ATTR_EMULATE_PREPARES => false,
    ]);
}

function saveRows(PDO $db, string $table, array $rows): void {
    if (!in_array($table,['rpf_games','rpf_streams'],true)) throw new InvalidArgumentException();
    $games = $table === 'rpf_games';
    $columns = $games
        ? 'id,game,library,station_index,name,description,genre,host,frequency,logo'
        : 'stationuuid,name,url,url_resolved,tested_url,favicon,country,language,tags,ios_playable,check_status,attempts,checked_at';
    $fields = explode(',', $columns);
    $updates = [];
    foreach (array_slice($fields, 1) as $field) {
        $updates[] = $games ? "$field=VALUES($field)"
            : "$field=IF(VALUES(checked_at)>=checked_at,VALUES($field),$field)";
    }
    $values = implode(',', array_fill(0, count($fields), '?'));
    $sql = "INSERT INTO $table ($columns) VALUES ($values) ON DUPLICATE KEY UPDATE ".implode(',', $updates);
    if ($db->getAttribute(PDO::ATTR_DRIVER_NAME)==='sqlite') {
        $assign = array_map(fn($field)=>"$field=excluded.$field",array_slice($fields,1));
        $sql = "INSERT INTO $table ($columns) VALUES ($values) ON CONFLICT($fields[0]) DO UPDATE SET "
            .implode(',', $assign).($games ? '' : ' WHERE excluded.checked_at>=checked_at');
    }
    $db->beginTransaction();
    try {
        $stmt = $db->prepare($sql);
        foreach ($rows as $row) {
            $stmt->execute(array_map(fn($field) => $row[$field], $fields));
        }
        $db->commit();
    } catch (Throwable $e) {
        $db->rollBack();
        throw $e;
    }
}

function checks(mixed $rows): array {
    if (!is_array($rows) || !array_is_list($rows) || !$rows || count($rows)>100) {
        throw new InvalidArgumentException();
    }
    foreach ($rows as &$row) {
        foreach (['stationuuid','name','url','url_resolved','tested_url','favicon','country','language','tags'] as $key) {
            if (!is_string($row[$key] ?? null) || strlen($row[$key])>8192) throw new InvalidArgumentException();
        }
        if (!preg_match('/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/iD',$row['stationuuid'])
            || trim($row['name'])==='' || mb_strlen($row['name'])>500
            || !is_bool($row['ios_playable'] ?? null) || !is_int($row['checked_at'] ?? null)
            || $row['checked_at']<1 || $row['checked_at']>time()+300) throw new InvalidArgumentException();
        $attempts = $row['attempts'] ?? null;
        if (!is_array($attempts) || !array_is_list($attempts) || count($attempts)>2) throw new InvalidArgumentException();
        $working = '';
        $status = 'invalid_url';
        foreach ($attempts as $attempt) {
            $url = $attempt['url'] ?? '';
            $status = $attempt['status'] ?? '';
            if ($working!=='' || !is_string($url) || strlen($url)>8192 ||
                !in_array($status,['ok','certificate_early','certificate_root','certificate_untrusted',
                    'certificate_date','tls','ats','timeout','dns','connection','playback'],true)) throw new InvalidArgumentException();
            $parts = parse_url($url);
            if (($parts['scheme']??'')!=='https' || empty($parts['host']) || isset($parts['user'])
                || preg_match('/[[:space:][:cntrl:]]/', $url)) throw new InvalidArgumentException();
            if ($status==='ok') $working = $url;
        }
        if ($row['ios_playable']!==($working!=='') || $row['tested_url']!==$working) throw new InvalidArgumentException();
        $row['check_status'] = $status;
        $row['attempts'] = json_encode($attempts,JSON_THROW_ON_ERROR|JSON_UNESCAPED_SLASHES);
        if (strlen($row['attempts'])>60000) throw new InvalidArgumentException();
        $row['ios_playable'] = (int)$row['ios_playable'];
    }
    return $rows;
}

function search(PDO $db, string $q, string $type, int $page, int $limit): array {
    $match = '%'.strtr($q,['!'=>'!!','%'=>'!%','_'=>'!_']).'%';
    $offset = ($page-1)*$limit;
    $read = function(string $sql, array $fields, string $order) use ($db,$match,$limit,$offset) {
        $where = implode(' OR ',array_map(fn($f)=>"$f LIKE ? ESCAPE '!'", $fields));
        $stmt = $db->prepare("$sql AND ($where) ORDER BY $order LIMIT $limit OFFSET $offset");
        $stmt->execute(array_fill(0,count($fields),$match));
        return $stmt->fetchAll();
    };
    $real = $read('SELECT stationuuid,name,url,tested_url AS url_resolved,favicon,favicon AS cached_favicon,
        tags,country,language,ios_playable,checked_at FROM rpf_streams WHERE ios_playable=1',
        match($type) {'name'=>['name'],'tag'=>['tags'],'language'=>['language'],default=>['name','tags','country','language']},
        'name,stationuuid');
    $games = $type==='language' ? [] : $read('SELECT * FROM rpf_games WHERE 1=1',
        match($type) {'name'=>['name','library','game'],'tag'=>['genre'],default=>['name','library','game','genre','host','description','frequency']},
        'game,station_index');
    return ['success'=>true,'query'=>$q,'type'=>$type,'real_radio'=>$real,'game_radio'=>$games,'sim_radio'=>[]];
}
