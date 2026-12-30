# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""./onylith get [MODEL]: fetches a converted model, checks every file and puts it in models/own. Standard library only, Python 3.9 or newer.
tools/models.json says what belongs to a model: the exact version on Hugging Face, and the size and SHA-256 of every file. Only a file that matches gets its real name.
Everything is collected in models/own/.get-NAME. A folder moves to its place when it is complete, so a half model is never seen. Stopped halfway? The same command goes on."""
import fcntl, hashlib, http.client, json, os, pathlib, re, shutil, ssl, sys, time, urllib.error, urllib.parse, urllib.request
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent)); import place
R = pathlib.Path(__file__).resolve().parent.parent; HOST = os.environ.get("ONYLITH_HUB", "https://huggingface.co"); SPARE = 5e9; BLOCK = 1 << 22      # ONYLITH_HUB: another server with the same paths, for the tests
def gb(n): return f"{n / 1e9:.1f} GB" if n >= 1e8 else f"{n / 1e6:.1f} MB"
def span(s): return f"{s / 3600:.1f} hours" if s >= 5400 else f"{s / 60:.0f} minutes" if s >= 90 else f"{s:.0f} seconds"
class Wrong(Exception): pass
def load():
    m = json.loads((R / "tools/models.json").read_text())
    for x in m.values():
        for f, (size, sha) in x["files"].items():
            if not re.fullmatch(r"[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+", f) or ".." in f or not re.fullmatch(r"[0-9a-f]{64}", sha) or size <= 0: raise Wrong(f"tools/models.json is damaged: {f}")
    return m
def request(url, at):
    q = urllib.request.Request(url, headers={"User-Agent": "onylith", "Range": f"bytes={at}-"} if at else {"User-Agent": "onylith"}); token = os.environ.get("HF_TOKEN")
    if token and HOST == "https://huggingface.co": q.add_unredirected_header("Authorization", "Bearer " + token)      # only for a model that is not public; not sent on to the server that keeps the files
    return urllib.request.urlopen(q, timeout=60)
class Line:      # one line with how far it is
    def __init__(self, done, total): self.done, self.total, self.first, self.t0, self.last = done, total, done, time.time(), 0
    def show(self, name, end=False):
        t = time.time()
        if not end and t - self.last < (0.5 if sys.stdout.isatty() else 30): return
        self.last = t; speed = (self.done - self.first) / max(t - self.t0, 0.1); left = f", about {span((self.total - self.done) / speed)} left" if speed > 1e4 and t - self.t0 > 5 and self.done < self.total else ""
        s = f"{100 * self.done / self.total:5.1f}%  {gb(self.done)} of {gb(self.total)}  {speed / 1e6:.0f} MB/s{left}   {name}"; print(("\r\033[K" + s[:shutil.get_terminal_size().columns - 1]) if sys.stdout.isatty() else s, end="" if sys.stdout.isatty() else "\n", flush=True)
def digest(p, upto=None):
    h = hashlib.sha256(); n = 0
    with open(p, "rb") as f:
        while True:
            b = f.read(BLOCK)
            if not b: return h, n
            h.update(b); n += len(b)
def fetch(url, to, size, sha, line, name):
    part = to.with_name(to.name + ".part"); fails = again = 0; h, n = hashlib.sha256(), 0
    if part.exists():
        if part.stat().st_size > size: part.unlink()
        else: print(f"\nChecking what is already here of {name}..." if part.stat().st_size > 1e9 else "", end="", flush=True); h, n = digest(part); line.done += n; line.first += n
    while True:
        try:
            if n < size:
                with request(url, n) as r, open(part, "ab" if n else "wb") as o:
                    if n and r.status != 206: line.done -= n; line.first = min(line.first, line.done); o.truncate(0); h, n = hashlib.sha256(), 0      # this server cannot go on halfway
                    elif n and not (r.headers.get("Content-Range") or "").startswith(f"bytes {n}-"): raise OSError("the server sent another part than asked")
                    while n < size:
                        b = r.read(min(BLOCK, size - n))
                        if not b: raise OSError("the connection was broken")
                        o.write(b); h.update(b); n += len(b); line.done += len(b); fails = 0; line.show(name)
            if h.hexdigest() == sha:
                with open(part, "rb") as o: os.fsync(o.fileno())      # the contents before the name
                os.replace(part, to); return
            part.unlink(); line.done -= n; line.first = min(line.first, line.done); h, n = hashlib.sha256(), 0; again += 1
            if again > 1: raise Wrong(f"{name} arrived damaged twice. Try again later; if it stays this way, please report it.")
            print(f"\n{name} arrived damaged. Fetching it once more.")
        except urllib.error.HTTPError as e:
            if e.code in (401, 403, 404): raise Wrong(f"The model cannot be fetched (error {e.code}). Perhaps it was moved: look for a newer version of Onylith.")
            fails += 1; wait(fails, f"error {e.code}")
        except (http.client.HTTPException, OSError) as e:      # URLError is an OSError too
            if getattr(e, "errno", None) == 28: raise Wrong("The disk is full. Make room and give the same command again: it goes on where it stopped.")
            if isinstance(getattr(e, "reason", None), ssl.SSLCertVerificationError): raise Wrong("This Python cannot check the certificate of the server. Python from python.org? Then open 'Install Certificates.command' once, in the folder Python 3.x in Applications. Or use the Python of Apple: /usr/bin/python3 onylith get qwen4")
            if getattr(e, "filename", None): raise Wrong(f"A file on this Mac cannot be written: {e}")
            fails += 1; wait(fails, getattr(e, "reason", None) or e)
def wait(fails, why):
    if fails > 8: raise Wrong(f"No connection ({why}). Give the same command again later: it goes on where it stopped.")
    s = min(60, 2 ** fails); print(f"\nThe connection failed ({why}). Trying again in {s} seconds.", flush=True); time.sleep(s if HOST.startswith("https://huggingface") else 0.05)
def get(name, own):
    m = load(); hit = [k for k in m if name and name.lower() in k]
    if len(hit) != 1:
        print("Models you can fetch:\n" + "\n".join(f"  ./onylith get {k:<8} {gb(sum(s for s, _ in x['files'].values())):>8}   {x['about']}" for k, x in m.items())); return 1 if name else 0
    x = m[hit[0]]; folders = sorted({f.split("/")[0] for f in x["files"]}); main = x["main"]; work = own / f".get-{main}"
    if place.INSTALLED and own != place.HERE and own.parent != own and not own.exists() and not own.is_relative_to(pathlib.Path.home()): raise Wrong(f"The folder with the models is not there: {own}. Is the disk connected? You choose the folder in the app, in Settings, Models.")
    own.mkdir(parents=True, exist_ok=True); lock = os.open(own, os.O_RDONLY)
    try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)      # two copies would write into the same file; the lock goes away by itself when the program ends
    except OSError: raise Wrong("Another window is already fetching a model. Wait until it is done, or stop it there.")
    have = [d for d in folders if (own / d / "index.json").exists()]; todo = {f: v for f, v in x["files"].items() if f.split("/")[0] not in have}
    if not todo: print(f"{main} is already in {place.short(own)}."); return 0
    for d in folders:
        if d not in have and (own / d).exists(): raise Wrong(f"{place.short(own / d)} exists but is not complete. Move it away or delete it, and give the same command again.")
    if have: print(f"Already in {place.short(own)}, left as it is: {', '.join(have)}")
    work.mkdir(parents=True, exist_ok=True); mark = work / "revision"
    if not mark.exists() or mark.read_text() != x["revision"]:      # another version, or from before this was written down: a file that seemed finished is checked again, the same size says little (the app does the same)
        for f in todo:
            if (work / f).exists(): os.replace(work / f, work / (f + ".part"))
        mark.write_text(x["revision"])
    total = sum(s for s, _ in todo.values()); done = {f for f, (s, _) in todo.items() if (work / f).exists() and (work / f).stat().st_size == s}
    here = sum(todo[f][0] for f in done); parts = sum(p.stat().st_size for p in work.glob("*/*.part")); need = total - here - parts; free = shutil.disk_usage(work).free
    print(f"{x['about']}\nFrom {HOST}/{x['repo']}\nLicense: {x['license']}\nStill to fetch: {gb(need)}. Free on this disk: {gb(free)}.")
    if free < need + SPARE: raise Wrong(f"Not enough room: {gb(need + SPARE - free)} more is needed ({gb(SPARE)} stays free for macOS and saved prompts).")
    line = Line(here, total)
    for f in sorted(todo, key=lambda f: todo[f][0]):      # small ones first: a problem shows at once
        if f in done: continue
        (work / f).parent.mkdir(exist_ok=True); fetch(f"{HOST}/{x['repo']}/resolve/{x['revision']}/{urllib.parse.quote(f)}", work / f, *todo[f], line, f)
    line.show("", True); print()
    for d in sorted(set(f.split("/")[0] for f in todo), key=lambda d: d == main): os.rename(work / d, own / d)      # the draft model first, so that the model never stands there without it
    shutil.rmtree(work, ignore_errors=True); print(f"Done: every file is complete and undamaged.\nStart with: ./onylith chat {hit[0]}"); return 0
def main(name=None, own=None):
    own = own or place.own()
    try: return get(name, own)
    except Wrong as e: print(f"\n{e}"); return 1
    except KeyboardInterrupt: print("\nStopped. The same command goes on where it stopped."); return 130
if __name__ == "__main__": sys.exit(main(*sys.argv[1:2]))
