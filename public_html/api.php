<?php
declare(strict_types=1);
ini_set('display_errors','0');
require dirname(__DIR__).'/src/catalog.php';
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
function reply(int $status,array $body): never {
    http_response_code($status);
    echo json_encode($body,JSON_UNESCAPED_UNICODE|JSON_INVALID_UTF8_SUBSTITUTE);
    exit;
}
function fail(int $status,string $error): never {
    reply($status,['success'=>false,'error'=>$error]);
}
try {
    $path = rtrim(parse_url($_SERVER['REQUEST_URI'],PHP_URL_PATH),'/');
    $method = $_SERVER['REQUEST_METHOD'];
    if ($path==='/api/import') {
        if ($method!=='POST') fail(405,'POST required');
        $config = require dirname(__DIR__).'/config.local.php';
        $token = $config['token'] ?? '';
        $auth = trim($_SERVER['HTTP_AUTHORIZATION'] ?? '');
        if ($auth==='') $auth = trim($_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '');
        if ($auth==='' && function_exists('getallheaders')) {
            $headers = array_change_key_case(getallheaders(), CASE_LOWER);
            $auth = trim($headers['authorization'] ?? '');
        }
        if ($auth==='') fail(401,'Authorization header missing');
        if (strlen($token)<32 || !preg_match('/^Bearer +([^[:space:]]+)$/iD',$auth,$match)
            || !hash_equals($token,$match[1])) fail(401,'Unauthorized');
        if (($_SERVER['HTTP_X_RPF_CHECK'] ?? '')==='1') {
            reply(200,['success'=>true,'authorized'=>true]);
        }
        $body = file_get_contents('php://input',false,null,0,1048577);
        if (strlen($body)>1048576) fail(413,'Batch too large');
        $rows = checks(json_decode($body,true,16,JSON_THROW_ON_ERROR));
        saveRows(database(),'rpf_streams',$rows);
        reply(200,['success'=>true,'received'=>count($rows)]);
    }
    if ($method!=='GET') fail(405,'GET required');
    if ($path==='/api/stations') {
        $uuid = $_GET['uuid'] ?? '';
        if (!is_string($uuid) || !$uuid) fail(400,'Missing uuid');
        $stmt = database()->prepare('SELECT stationuuid,name,url,tested_url AS url_resolved,favicon,
            favicon AS cached_favicon,country,language,tags,ios_playable,checked_at FROM rpf_streams WHERE ios_playable=1 AND stationuuid=?');
        $stmt->execute([$uuid]);
        $row = $stmt->fetch();
        if (!$row) fail(404,'Station not found');
        reply(200,['success'=>true,'data'=>$row]);
    }
    if ($path!=='/api/search') fail(404,'Unknown route');
    $q = $_GET['q'] ?? '';
    $type = $_GET['type'] ?? 'all';
    if (!is_string($q) || strlen($q)>512 || !in_array($type,['all','name','tag','language'],true)) fail(400,'Invalid query');
    reply(200,search(database(),trim($q),$type,max(1,min(100000,(int)($_GET['page']??1))),max(1,min(100,(int)($_GET['limit']??50)))));
} catch (InvalidArgumentException|JsonException $e) {
    fail(400,'Invalid batch');
} catch (Throwable $e) {
    fail(500,'Catalog unavailable');
}
