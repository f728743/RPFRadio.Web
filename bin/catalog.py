"""Generate only searchable station metadata from local RPF exports."""
import json
import sys
import ast
import hashlib
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv)>1 else Path.home() / "Developer/GTA Radio Sources"
rows = []
database = Path(__file__).resolve().parents[1] / "database"
series = json.loads((database / "series.json").read_text())
# Read the copier's constants without executing the copy operation.
tree = ast.parse((root / "copy_radio.py").read_text())
constants = {node.targets[0].id: node.value for node in tree.body
             if isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name)}
owner = ast.literal_eval(constants["OWNERS"])[0]
sources = {ast.literal_eval(k): root / ast.literal_eval(v.right)
           for k, v in zip(constants["LIBRARIES"].keys, constants["LIBRARIES"].values)}
if len(series) != len(sources) or {s["repository"] for s in series} != set(sources):
    raise ValueError("Check series against copy_radio.py")
for item in series:
    game = item["id"]
    if item["owner"] != owner or item["manifest_path"] != "rpf_radio.json":
        raise ValueError(f"Incorrect source for {game}")
    folder = sources[item["repository"]]
    data = json.loads((folder / item["manifest_path"]).read_text())
    item["title"] = data["title"]
    for image in [item["logo"], item["cover_logo"]]:
        if image and not (folder / image).is_file():
            raise ValueError(f"Missing {image}")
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
if len({r["id"] for r in rows}) != len(rows) or len({r["game"] for r in rows}) != len(series):
    raise ValueError("Duplicate station or empty library")
(database / "series.json").write_text(json.dumps(series, ensure_ascii=False, indent=2)+"\n")
target = database / "games.json"
target.write_text(json.dumps(rows,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
print(len(rows), "stations")
