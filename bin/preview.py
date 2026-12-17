"""Rebuild the local, disposable SQLite preview without accessing MySQL."""
import json
import re
import sqlite3
from pathlib import Path

directory = Path(__file__).resolve().parents[1] / "database"
schema = (directory / "schema.sql").read_text()
schema = re.sub(r" ENGINE=InnoDB[^;]+", "", schema)
schema = re.sub(r",\s+INDEX active_streams [^\n]+", "", schema)
rows = json.loads((directory / "games.json").read_text())
with sqlite3.connect(directory / "catalog.sqlite") as db:
    db.executescript(schema)
    db.execute("DELETE FROM rpf_games")
    db.execute("DELETE FROM rpf_series")
    db.executemany("""INSERT INTO rpf_series VALUES
        (:id,:title,:logo,:cover_title,:cover_logo,:owner,:repository,:branch,:manifest_path,:sort_order,:aliases)""",
        json.loads((directory / "series.json").read_text()))
    db.executemany("""INSERT INTO rpf_games VALUES
        (:id,:game,:library,:station_index,:name,:description,:genre,:host,:frequency,:logo)""", rows)
    print(db.execute("SELECT game,count(*) FROM rpf_games GROUP BY game").fetchall())
