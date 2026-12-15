<?php
if (PHP_SAPI!=='cli-server') exit;
if (str_starts_with($_SERVER['REQUEST_URI'],'/api/')) {
    require __DIR__.'/../public_html/api.php';
}
return false;
