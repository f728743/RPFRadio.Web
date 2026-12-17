"""Export every checked station, including failures, without changing the source."""
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def verify(records, expected):
    with tempfile.TemporaryDirectory() as tmp, sqlite3.connect(Path(tmp)/'restore.sqlite') as db:
        schema = (ROOT/'database/schema.sql').read_text().split('CREATE TABLE IF NOT EXISTS rpf_streams (')[1]
        db.execute('CREATE TABLE rpf_streams (' + schema.split(',\n INDEX')[0] + ')')
        for row in records:
            attempts = row['attempts']
            status = attempts[-1]['status'] if attempts else 'invalid_url'
            if not isinstance(row['ios_playable'], bool) or row['ios_playable'] != (status == 'ok'):
                raise ValueError('Invalid playback flag')
            db.execute('''INSERT INTO rpf_streams VALUES
                (:stationuuid,:name,:url,:url_resolved,:tested_url,:favicon,:country,:language,:tags,
                 :ios_playable,:check_status,:attempts,:checked_at)''',
                dict(row, attempts=json.dumps(attempts, ensure_ascii=False), check_status=status))
        db.commit()
        counts = db.execute('SELECT count(*),sum(ios_playable) FROM rpf_streams').fetchone()
        if counts != expected or db.execute('PRAGMA integrity_check').fetchone()[0] != 'ok':
            raise ValueError('Restore failed')
        db.row_factory = sqlite3.Row
        for original, restored in zip(records, db.execute('SELECT * FROM rpf_streams ORDER BY rowid')):
            row = dict(restored)
            row['attempts'] = json.loads(row['attempts'])
            row['ios_playable'] = bool(row['ios_playable'])
            if 'check_status' not in original:
                del row['check_status']
            if row != original:
                raise ValueError('Restore mismatch')
        return counts


def publish(path, expected):
    records = json.loads(path.read_bytes())
    total, good = verify(records, expected)
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    final = path.with_suffix('')
    if final.exists():
        raise FileExistsError(final)
    path.rename(final)
    final.with_suffix('.sha256').write_text(f'{digest}  {final.name}\n')
    print(final)
    print(f'Всего {total}, работают {good}, не работают {total-good}. Восстановление проверено.')


def export(source):
    with sqlite3.connect(source.resolve().as_uri()+'?mode=ro', uri=True) as db:
        db.execute('BEGIN')
        counts = db.execute('SELECT count(*),sum(good) FROM station WHERE report IS NOT NULL').fetchone()
        if not counts[0] or db.execute('SELECT count(*) FROM outbox').fetchone()[0]:
            raise ValueError('Empty catalog or unacknowledged reports')
        path = source.parent/'stations.json.part'
        with path.open('x') as out:
            out.write('[\n')
            for i, (uuid, report) in enumerate(db.execute('SELECT uuid,report FROM station WHERE report IS NOT NULL ORDER BY uuid')):
                item = json.loads(report)
                if uuid != item['stationuuid']:
                    raise ValueError('UUID mismatch')
                if i:
                    out.write(',\n')
                out.write(json.dumps(item, ensure_ascii=False, separators=(',',':')))
            out.write('\n]\n')
    publish(path,counts)


if __name__ == '__main__':
    os.umask(0o077)
    export(Path(sys.argv[1]))
