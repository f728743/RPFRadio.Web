"""Generate only searchable station metadata from local RPF exports."""
import json
import sys
import hashlib
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv)>1 else Path.home() / "Developer/GTA Radio Sources"
rows = []
for number in (4,5,6):
    game = f"gta{number}"
    folder = root / f"GTA{number}Radio/GTA{number}RadioExtractor/data"
    path = folder / ("M4A" if number == 4 else "Exports/M4A") / "rpf_radio.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    for index, station in enumerate(data["stations"]):
        if station["kind"] != "radio":
            continue
        meta = station["metadata"]
        name = station["name"]
        if not name.strip() or not meta["description"].strip():
            raise ValueError(f"Missing metadata in {game} at {index}")
        key = hashlib.sha256(name.encode()).hexdigest()[:20]
        rows.append(dict(id=f"{game}-{key}", game=game, library=data["title"],
                         station_index=index, name=name,
                         **{k:meta.get(k,"") for k in ("description","genre","host","frequency","logo")}))
if len({r["id"] for r in rows}) != len(rows) or len({r["game"] for r in rows}) != 3:
    raise ValueError("Duplicate station or empty library")
target = Path(__file__).resolve().parents[1] / "database/games.json"
target.write_text(json.dumps(rows,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
print(len(rows), "stations")
