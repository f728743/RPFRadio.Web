<?php
// Offline preview only. Never load a local diagnostic file into production.
if (PHP_SAPI!=='cli' || getenv('RPF_PREVIEW')!=='1' || empty($argv[1])) exit(1);
require_once __DIR__.'/../src/catalog.php';
$db = database();
$file = new SplFileObject($argv[1]);
foreach ($file as $line) {
    if (!trim((string)$line)) continue;
    saveRows($db,'rpf_streams',checks([json_decode($line,true,16,JSON_THROW_ON_ERROR)]));
}
print_r($db->query('SELECT check_status,COUNT(*) AS total FROM rpf_streams GROUP BY check_status')->fetchAll());
