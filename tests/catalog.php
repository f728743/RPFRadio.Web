<?php
require_once __DIR__.'/../src/catalog.php';
function verify(bool $ok): void {
    if (!$ok) throw new RuntimeException('Check failed at '.debug_backtrace()[0]['line']);
}
$db = new PDO('sqlite::memory:',null,null,[PDO::ATTR_DEFAULT_FETCH_MODE=>PDO::FETCH_ASSOC]);
$schema = file_get_contents(__DIR__.'/../database/schema.sql');
$schema = preg_replace('/ ENGINE=InnoDB[^;]+/', '', $schema);
$db->exec(preg_replace('/,\s+INDEX active_streams [^\n]+/','',$schema));
$rows = json_decode(file_get_contents(__DIR__.'/../database/games.json'),true,flags:JSON_THROW_ON_ERROR);
saveRows($db,'rpf_games',$rows);
saveRows($db,'rpf_games',$rows);
verify(count($rows)===81);
$check = ['stationuuid'=>'960cca40-0601-11e8-ae97-52543be04c81','name'=>'Rock 100%',
          'url'=>'http://example.org','url_resolved'=>'','tested_url'=>'https://example.org',
          'favicon'=>'','country'=>'','language'=>'en','tags'=>'rock','ios_playable'=>true,'checked_at'=>time(),
          'attempts'=>[['status'=>'tls','url'=>'https://bad.example'],['status'=>'ok','url'=>'https://example.org']]];
saveRows($db,'rpf_streams',checks([$check]));
saveRows($db,'rpf_streams',checks([array_replace($check,['checked_at'=>1,'ios_playable'=>false,'tested_url'=>'','attempts'=>[]])]));
$result = search($db,'rock','all',1,100);
$keys = array_keys($result);
sort($keys);
verify($keys===['game_radio','query','real_radio','success','type']);
verify(count($result['real_radio'])===1 && count($result['game_radio'])>0);
verify($result['real_radio'][0]['url_resolved']===$check['tested_url']);
verify(count(search($db,'','all',1,100)['game_radio'])===81);
verify(count(search($db,'%','all',1,100)['real_radio'])===1);
verify(!search($db,'en','language',1,2)['game_radio']);
verify(!search($db,'rock','tag',2,1)['real_radio']);
$failed = array_replace($check,['ios_playable'=>false,'tested_url'=>'','attempts'=>[
    ['url'=>'https://bad.example','status'=>'tls','code'=>-1200]]]);
saveRows($db,'rpf_streams',checks([$failed]));
verify($db->query('SELECT check_status FROM rpf_streams')->fetchColumn()==='tls');
verify(!search($db,'rock','all',1,20)['real_radio']);
foreach ([[],[$check+[] ,[]],[array_replace($check,['tested_url'=>'http://example.org'])],array_fill(0,101,$check)] as $invalid) {
    try { checks($invalid); throw new RuntimeException('Accepted invalid input'); }
    catch (InvalidArgumentException $expected) {}
}
echo "Catalog checks passed\n";
