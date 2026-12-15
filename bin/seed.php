<?php
if (PHP_SAPI !== 'cli') exit;
require __DIR__.'/../src/catalog.php';
$rows = json_decode(file_get_contents(__DIR__.'/../database/games.json'), true, flags: JSON_THROW_ON_ERROR);
saveRows(database(),'rpf_games',$rows);
echo count($rows)." stations\n";
