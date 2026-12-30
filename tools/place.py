# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Where the models are. In an unpacked package or the source: models/own. Installed with install.sh: the folder that the app uses, so that nobody has to fetch a model twice."""
import json, pathlib
R = pathlib.Path(__file__).resolve().parent.parent; HERE = R / "models/own"; INSTALLED = (R / ".installed").exists()
def own():
    if not INSTALLED: return HERE
    d = pathlib.Path.home() / "Library/Application Support/Onylith"
    try: chosen = json.loads((d / "settings.json").read_text()).get("modelFolder") or ""      # chosen in the app, under Settings
    except (OSError, ValueError, AttributeError): chosen = ""
    if chosen: return pathlib.Path(chosen)
    return d / "Modellen" if (d / "Modellen").exists() and not (d / "Models").exists() else d / "Models"      # the same rule as in the app
def short(p, root=R):
    try: return "~/" + str(pathlib.Path(p).relative_to(pathlib.Path.home())) if INSTALLED else str(pathlib.Path(p).relative_to(root))
    except ValueError: return str(p)
