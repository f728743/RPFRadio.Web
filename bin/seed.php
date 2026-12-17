<?php
if (PHP_SAPI !== 'cli') exit;
require __DIR__.'/../src/catalog.php';
echo seedCatalog(database(),__DIR__.'/../database')." stations\n";
