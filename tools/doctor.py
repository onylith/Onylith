# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""./onylith doctor [--full]: looks whether everything Onylith needs is in order, and says what to do when it is not. Standard library only, Python 3.9 or newer.
It only looks: it changes nothing, starts nothing, stops nothing and sends nothing. The output names busy and crashing programs and the models, and those names can say something about the user: whoever posts it in public should read it first.
Every check gives (level, what, advice). Levels: "good", "note" (it works, but slower or not for long) and "wrong" (it will not work)."""
import fcntl, getpass, hashlib, json, os, pathlib, platform, random, re, shlex, shutil, socket, subprocess, sys, time
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent)); import place
R = pathlib.Path(__file__).resolve().parent.parent; GB = 1e9
def sh(*c):
    try: return subprocess.run(c, capture_output=True, text=True, timeout=10, errors="replace").stdout
    except (OSError, subprocess.TimeoutExpired): return ""
def ctl(name): return sh("/usr/sbin/sysctl", "-n", name).strip()
def gb(n): return f"{n / GB:.1f} GB" if n >= 1e8 else f"{n / 1e6:.1f} MB"
def first(s, d=0): m = re.search(r"[\d.]+", s.replace(",", ".")); return float(m[0]) if m else d

# ---------------------------------------------------------------- this Mac
def chip():
    name = ctl("machdep.cpu.brand_string") or platform.machine(); m = re.match(r"Apple M(\d+)", name)
    if platform.machine() != "arm64" and not m: return "wrong", f"Chip: {name}", "Onylith needs a Mac with an Apple chip, M2 or newer."
    if m and int(m[1]) < 2: return "wrong", f"Chip: {name}", "Onylith uses instructions that the M1 does not have. You need an M2 or newer."
    return "good", f"Chip: {name}", ""
def system():
    v = platform.mac_ver()[0]; n = tuple(int(x) for x in re.findall(r"\d+", v)[:2]) or (0,)
    if n < (15, 2): return "wrong", f"macOS {v}", "The engine does not start on this version. Update macOS (System Settings > General > Software Update)."
    if n < (26,): return "note", f"macOS {v}", "Onylith was tested on macOS 26. It may work here, but nobody has tried it yet."
    return "good", f"macOS {v}", ""
def memory():
    n = int(ctl("hw.memsize") or 0); s = f"Memory: {n / 2 ** 30:.0f} GB"
    if n < 15 * 2 ** 30: return "wrong", s, "The models need 16 GB. With less, only a small model could fit."
    return "good", s, ""
def pressure():
    total = int(ctl("hw.memsize") or 0) or 16 * 2 ** 30; level, free = int(ctl("kern.memorystatus_vm_pressure_level") or 1), int(ctl("kern.memorystatus_level") or 100); m = re.search(r"used = ([\d.,]+)M", ctl("vm.swapusage")); swap = float(m[1].replace(",", ".")) / 1024 if m else 0
    s = f"Memory in use now: {100 - free}%, and {swap:.1f} GB moved to the disk (swap)"
    if level >= 4: return "note", s, "macOS is short of memory. Close heavy programs, or restart the Mac."
    if level >= 2 or (swap > total / 2 ** 32 and free < 40): return "note", s, "macOS is getting short of memory. Close programs you do not need; it makes Onylith faster."
    return "good", s, ""
def heavy(ps=None):
    """Other programs that use much memory or computing time. Helpers count for their app."""
    use = {}; me = os.getpid()
    for l in (ps if ps is not None else sh("/bin/ps", "-axo", "pid=,rss=,pcpu=,comm=")).splitlines():
        p = l.split(None, 3)
        if len(p) < 4 or not p[0].isdigit() or int(p[0]) == me or os.path.basename(p[3]) == "engine": continue      # our own engine, also the one inside the app
        m = re.search(r"/([^/]+)\.app/", p[3]); name = m[1] if m else os.path.basename(p[3]); u = use.setdefault(name, [0, 0]); u[0] += int(p[1]) * 1024; u[1] += first(p[2])
    big = sorted(((n, a, c) for n, (a, c) in use.items() if n not in ("Onylith", "kernel_task") and (a > 2e9 or c > 80)), key=lambda x: -x[1])[:4]
    if not big: return "good", "No other program uses much memory or computing time", ""
    return "note", "Busy programs: " + ", ".join(f"{n} ({gb(a)}, {c:.0f}% of a core)" for n, a, c in big), "They take memory and time away from the model. Close what you do not need when an answer is slow."
def power():
    if re.search(r"\b(low)?powermode\s+1", sh("/usr/bin/pmset", "-g")): return "note", "Low Power Mode is on", "It makes the graphics chip slower. Turn it off in System Settings > Energy (or Battery)."
    m = re.search(r"CPU_Speed_Limit\s*=\s*(\d+)", sh("/usr/bin/pmset", "-g", "therm"))
    if m and int(m[1]) < 100: return "note", f"The Mac is too warm and runs at {m[1]}% of its speed", "Give it air and let it cool down."
    hot = re.search(r"(\d+)\s*$", sh("/usr/bin/notifyutil", "-g", "com.apple.system.thermalpressurelevel"))
    if hot and int(hot[1]) > 0: return "note", "The Mac is warm and slows itself down", "Give it air and let it cool down."
    return "good", "Low Power Mode is off" + (", and the Mac is not too warm" if hot else ""), ""
def crashing(uid=None, every=600):
    """Background programs of this user that keep stopping and are started again and again: each start costs a moment of everything."""
    uid = os.getuid() if uid is None else uid; bad = []; m = re.search(r"sec = (\d+)", ctl("kern.boottime")); up = max(time.time() - int(m[1]), 600) if m else 86400
    for l in sh("/bin/launchctl", "list").splitlines()[1:]:
        p = l.split("\t")
        if len(p) != 3 or p[2].startswith(("com.apple.", "application.")): continue
        t = sh("/bin/launchctl", "print", f"gui/{uid}/{p[2]}"); runs = re.search(r"^\s*runs = (\d+)", t, re.M); code = re.search(r"^\s*last exit code = (\d+)", t, re.M); killed = re.search(r"^\s*last terminating signal = \S", t, re.M)
        if "run interval" in t or "calendar" in t: continue      # made to run now and then
        if runs and int(runs[1]) > 50 and int(runs[1]) > up / every and (killed or code and int(code[1])): bad.append((int(runs[1]), p[2]))
    if not bad: return "good", "No background program keeps crashing", ""
    bad.sort(reverse=True); return "note", "Keeps crashing and starting again: " + ", ".join(f"{n} ({k:,} times)" for k, n in bad[:3]), "This has nothing to do with Onylith, but it takes time from the processor all day. Repair or remove that program."

# ---------------------------------------------------------------- Onylith itself
def engine():
    e = R / "bin/engine"
    if not e.exists(): return "wrong", "The engine is not there", "Give the install line again." if place.INSTALLED else "Build it with: ./build.sh"
    if not os.access(e, os.X_OK): return "wrong", "The engine may not be started", "Give this command once: chmod +x " + shlex.quote(str(e))
    if "com.apple.quarantine" in sh("/usr/bin/xattr", str(e)): return "wrong", "macOS blocks the engine, because it was downloaded", "Give this command once, in this folder: xattr -dr com.apple.quarantine ."
    lost = [f for f in ("src/kernels.metal", "src/moe.metal", "src/wide.metal", "src/nemo.metal", "models/own/tokenizer.bin", "models/own/tokenizer-qwen4.bin") if not (R / f).exists()]
    if lost: return "wrong", "Parts of Onylith are missing: " + ", ".join(lost), "Give the install line again." if place.INSTALLED else "Unpack the download again, or fetch the source again."
    v = (R / "VERSION").read_text().strip() if (R / "VERSION").exists() else "?"; return "good", f"Onylith {v}, engine in place", ""
def models(own): return [d for d in (sorted(own.iterdir()) if own.is_dir() else []) if d.is_dir() and not d.name.startswith(".")]
def draftOf(name, own):
    base = name.rsplit("-", 1)[0]; return any((own / x / "index.json").exists() for x in (name + "-draft", base + "-draft", base + "-flash"))
def known():
    try: return {f.split("/")[0]: k for k, x in json.loads((R / "tools/models.json").read_text()).items() for f in x["files"]}, [x["files"] for x in json.loads((R / "tools/models.json").read_text()).values()]
    except (OSError, ValueError, KeyError): return {}, []
def model(d, own, full=False, say=lambda s: None):
    """One folder: is every file there and long enough? full: read everything and compare the SHA-256 with the list."""
    if not (d / "index.json").exists() and any((d / x).exists() for x in ("done.bin", "done.txt", "parts.json", "index-fixed.json")) or list(d.glob("*.tmp")): return "note", f"{d.name}: converting this model is not finished", "Give the same convert command again: it goes on where it stopped (https://github.com/onylith/Onylith/blob/main/docs/MODELS.md)."
    if not (d / "index.json").exists(): return "wrong", f"{d.name}: no index.json, so this model is not complete", "Move the folder away or delete it, and fetch the model again."
    try: j = json.loads((d / "index.json").read_text()); need = int(j["size"])
    except (OSError, ValueError, KeyError, TypeError): return "wrong", f"{d.name}: index.json is damaged", "Fetch or convert the model again."
    helper = d.name.endswith(("-draft", "-flash")); again = "Move the folder away and fetch the model again: ./onylith get " + known()[0][d.name] if d.name in known()[0] else "Convert the model again, see https://github.com/onylith/Onylith/blob/main/docs/MODELS.md."
    def size(n): return (d / n).stat().st_size if (d / n).exists() else -1
    if size("fixed.bin") != need: return "wrong", f"{d.name}: fixed.bin is {'missing' if size('fixed.bin') < 0 else 'not whole'}", again
    if not helper and j.get("experts") or (d / "experts.bin").exists():
        most = int(j.get("layers") or 0) * int(j.get("experts") or 0) * int(j.get("stride") or 0)      # Gemma's index says how long it must be
        if size("experts.bin") <= 0 or most and size("experts.bin") != most: return "wrong", f"{d.name}: experts.bin is {'missing' if size('experts.bin') <= 0 else 'not whole'}", again
    files = {f.split("/")[1]: v for m in known()[1] for f, v in m.items() if f.split("/")[0] == d.name}; wrong = [f for f, (n, _) in files.items() if f not in ("LICENSE", "NOTICE", "ahead.bin") and size(f) != n]; slow = "ahead.bin" in files and size("ahead.bin") != files["ahead.bin"][0]
    total = sum(f.stat().st_size for f in d.iterdir() if f.is_file()); s = f"{d.name}: {gb(total)}"
    if wrong and full is False and any(size(f) < 0 for f in wrong): return "wrong", f"{d.name}: {', '.join(wrong)} missing", again
    if full:
        for f in sorted(x.name for x in d.glob("*.bin")):
            n, sha = files.get(f, (0, ""))
            say(f"reading {d.name}/{f}"); h = hashlib.sha256()
            try:
                with open(d / f, "rb") as o:
                    fcntl.fcntl(o, 48, 1)      # F_NOCACHE: do not push everything else out of the memory
                    while True:
                        b = o.read(1 << 24)
                        if not b: break
                        h.update(b)
            except OSError as e: return "wrong", f"{d.name}: {f} cannot be read ({e.strerror})", "The disk may be failing. Make a backup, and check it with Disk Utility."
            if sha and size(f) == n and h.hexdigest() != sha: return "wrong", f"{d.name}: {f} is not the file that belongs to this version", "Did you convert this model yourself? Then it may just be another version. Otherwise it is damaged. " + again
        s += ", every file read" + (" and undamaged" if files and not wrong else "; the disk gave no errors, but there is no list to compare it with" if not files else "")
    if wrong: return "note", f"{s}, but not the version that ./onylith get fetches", "Fine if you converted it yourself. Otherwise fetch it again."
    if slow: return "note", s + ", without the right ahead.bin", "It works, but slower. Give this command once: cp " + shlex.quote(str(R / "extra/qwen4-unbound/ahead.bin") if place.INSTALLED else "extra/qwen4-unbound/ahead.bin") + " " + shlex.quote(f"{d}/" if place.INSTALLED else f"models/own/{d.name}/")
    if not full: s += ", complete"
    if not helper and not draftOf(d.name, own) and not d.name.startswith("minicpm5"): return "note", s + ", without its draft model", "It works, but writes much slower. See https://github.com/onylith/Onylith/blob/main/docs/MODELS.md."
    return "good", s, ""
def speed(own):
    """Reads some pieces of 2 MB from all over the largest file, eight at a time, past the cache of macOS."""
    f = max((x for d in models(own) for x in d.glob("*.bin")), key=lambda x: x.stat().st_size, default=None)
    if not f or f.stat().st_size < 4e8: return None
    from concurrent.futures import ThreadPoolExecutor
    n, k = 2 << 20, 128; end = f.stat().st_size // n; rnd = random.Random(); fd = os.open(f, os.O_RDONLY)
    try:
        fcntl.fcntl(fd, 48, 1); at = [rnd.randrange(end) * n for _ in range(k)]; t = time.time()
        with ThreadPoolExecutor(8) as p: got = sum(p.map(lambda a: len(os.pread(fd, n, a)), at))
        v = got / (time.time() - t) / GB
    except OSError as e: return "wrong", f"The disk gives errors while reading ({e.strerror})", "Make a backup, and check the disk with Disk Utility."
    finally: os.close(fd)
    if v > 15: return "good", "The speed of the disk was not measured: the model is still in the memory of macOS", ""      # no disk in a Mac is that fast
    s = f"The disk with the models reads {v:.1f} GB per second"
    if v < 0.6: return "note", s, "That is slow. Models that work from the disk (Qwen4, Gemma, Mistral) will be slow too, unless they fit in the memory of this Mac as a whole. Put them on the internal disk or on a fast external SSD (Thunderbolt or USB4)."
    if v < 1.8: return "note", s, "Models that work from the disk will write slower than on a newer Mac. An external disk or another busy program can be the cause."
    return "good", s, ""
def room(own):
    free = shutil.disk_usage(R).free; there = shutil.disk_usage(own if own.is_dir() else R).free; s = f"Free on the disk: {gb(free)}" + (f", and {gb(there)} on the disk with the models" if abs(free - there) > 1e8 else ""); none = not [d for d in models(own) if (d / "index.json").exists()]
    if free < 4e9: return "note", s, "Too little to save prompts, so Onylith has to read everything again after a restart. Make room."
    if none and there < 37e9: return "note", s, f"Qwen4 needs about 37 GB while you download it. Free up another {gb(37e9 - there)} first."
    if free < 7.5e9 and (own / "qwen4-unbound/index.json").exists(): return "note", s, "Not enough to save a very long chat of Qwen4 (up to 3.6 GB, and 3 GB stay free): it would be read again after a pause or a restart, which can take half an hour."
    if there < 10e9: return "note", s, "Enough to work, but not for another model."
    return "good", s, ""
def unfinished(own):
    n = sum(p.stat().st_size for d in own.glob(".get-*") for p in d.rglob("*") if p.is_file()) if own.is_dir() else 0
    return ("note", f"A download that was not finished takes {gb(n)}", "Go on with the same command (./onylith get ...), or delete the folder " + place.short(own, R) + "/.get-...") if n else None
def port(n=8080):
    with socket.socket() as s:
        s.settimeout(1)
        if s.connect_ex(("127.0.0.1", n)): return "good", f"Port {n} is free for the server", ""
    who = [l.split()[0] for l in sh("/usr/sbin/lsof", "-nP", f"-iTCP:{n}", "-sTCP:LISTEN").splitlines()[1:]]; name = who[0].replace("\\x20", " ") if who else "another program"
    if name == "engine": return "good", f"Port {n}: a server of Onylith is running", ""
    return "note", f"Port {n} is in use by {name}", f"Close it, or give the server another port, for example: ./onylith server qwen4 {n + 1}"
def running():
    if int(ctl("hw.memsize") or 0) > 30 * 2 ** 30: return None      # room enough for two
    n = [l.split(None, 1) for l in sh("/bin/ps", "-axo", "rss=,comm=").splitlines() if os.path.basename(l.strip().split(None, 1)[-1]) == "engine"]
    if len(n) > 1: return "note", f"{len(n)} engines are running at the same time", "Two models hardly ever fit in this memory together. Stop one: the app, a chat or a server in another window."
    return None

def run(full=False, own=None, show=print):
    own = own or place.own(); tty = sys.stdout.isatty(); B, X = ("\033[1m", "\033[0m") if tty else ("", ""); mark = {"good": "\033[32mok\033[0m   ", "note": "\033[33mnote\033[0m ", "wrong": "\033[31mWRONG\033[0m"} if tty else {"good": "ok   ", "note": "note ", "wrong": "WRONG"}; seen = {"good": 0, "note": 0, "wrong": 0}
    def one(f, *a, **k):
        try: r = f(*a, **k)
        except Exception as e: r = "note", f"The check \"{getattr(f, '__name__', '?')}\" did not work here ({type(e).__name__})", "Please report this: github.com/onylith/Onylith/issues"
        if r is None: return
        if tty: show("\r\033[K", end="")
        me = [x for x in {getpass.getuser(), pathlib.Path.home().name} if len(x) > 2]; r = tuple(re.sub("|".join(map(re.escape, me)), "USER", x, flags=re.I) if me else x for x in r)
        seen[r[0]] += 1; show(f"{mark[r[0]]}  {r[1]}" + (f"\n       {r[2]}" if r[2] else ""))
    say = (lambda s: show(f"\r\033[K       {s}...", end="", flush=True)) if tty else (lambda s: None)
    show(f"{B}This Mac{X}"); [one(f) for f in (chip, system, memory, pressure, heavy, power, crashing)]
    show(f"\n{B}Onylith{X}"); [one(f) for f in (engine, running, port)]; one(room, own); one(unfinished, own)
    show(f"\n{B}Models{X}"); m = models(own)
    if not [d for d in m if not d.name.endswith(("-draft", "-flash"))]: one(lambda: ("wrong", "There is no model yet", "Get one with: ./onylith get qwen4 (31.8 GB)"))
    try: fast = speed(own)      # before everything is read: macOS keeps what was read in memory, and then that would be measured
    except Exception as e: fast = "note", f"The speed of the disk could not be measured ({type(e).__name__})", ""
    for d in m: one(model, d, own, full, say)
    one(lambda: fast)
    show("\n" + (f"{B}{seen['wrong']} thing{'s' if seen['wrong'] > 1 else ''} to repair.{X}" if seen["wrong"] else f"{B}Nothing is broken{X}" + (f"; {seen['note']} note{'s' if seen['note'] > 1 else ''} above can make it faster or safer." if seen["note"] else ".")) + ("" if full else "\nTo read every model file completely: ./onylith doctor --full")); return 1 if seen["wrong"] else 0
def main(*a):
    if [x for x in a if x != "--full"]: print("Use: ./onylith doctor [--full]"); return 2
    return run("--full" in a)
if __name__ == "__main__": sys.exit(main(*sys.argv[1:]))
