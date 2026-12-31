// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
// Memory is promised before it is taken. Memory for the GPU cannot be swapped out: two engines of 11 GB on a Mac with 16 GB leave macOS nothing to run on,
// and it restarts itself (this happened on 30 Dec 2026). So every engine writes down what it is going to use, and one that does not fit does not start.
#pragma once
#include "arch.h"
#include <algorithm>
#include <cerrno>
#include <cstdlib>
#include <dirent.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <string>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <vector>

namespace room {
inline double physical() { uint64_t v = 0; size_t n = sizeof v; return sysctlbyname("hw.memsize", &v, &n, nullptr, 0) ? 0 : (double)v; }
inline double wired() { vm_statistics64 v; mach_msg_type_number_t n = HOST_VM_INFO64_COUNT; const mach_port_t host = mach_host_self(); const bool ok = !host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&v, &n); mach_port_deallocate(mach_task_self(), host); return ok ? v.wire_count * (double)vm_kernel_page_size : 0; }
// One folder for the whole Mac: engines of two users share the same memory. Everyone may add a file, nobody can remove that of another.
inline std::string folder() {
    if (const char* s = getenv("ENGINE_ROOM")) { mkdir(s, 0700); return s; }
    const char* s = "/Users/Shared/.onylith-engines"; if (!mkdir(s, 0700)) chmod(s, 01777);
    struct stat i; if (lstat(s, &i) || (S_ISDIR(i.st_mode) && (i.st_mode & S_ISVTX))) return s;      // not there: take() says so
    fprintf(stderr, "warning: %s is not the folder it should be: do not start a second engine\n", s); return "/dev/null";      // a link that somebody else put there: stay away from it
}
// Somebody else may have put anything under these names. So a file is made new or only read: nothing that was there already is emptied or gets other rights (it could be a second name for a file of the user).
inline int gateway(const std::string& p) {
    int fd = open(p.c_str(), O_RDONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0644); if (fd >= 0) { fchmod(fd, 0644); return fd; }
    return errno == EEXIST ? open(p.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW) : -1; }

// What other living engines have promised. Each holds a lock on its own file; macOS drops that lock when the engine ends, however it ends. Call this with the gate locked.
struct Others { double bytes = 0; int pid = 0; };
inline Others others(const std::string& dir) {
    Others o; std::vector<int> known{getpid()}; auto add = [&](double x, int pid) { if (x > o.bytes / 2) o.pid = pid; o.bytes += x; };
    std::vector<std::string> names; if (DIR* d = opendir(dir.c_str())) { while (auto e = readdir(d)) names.push_back(e->d_name); closedir(d); }
    for (auto& name : names) { if (name.rfind("engine-", 0)) continue;
        const std::string path = dir + "/" + name; const int fd = open(path.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW); struct stat i; if (fd < 0) continue; if (fstat(fd, &i) || !S_ISREG(i.st_mode)) { close(fd); continue; }
        if (!flock(fd, LOCK_EX | LOCK_NB)) unlink(path.c_str());      // its engine is gone
        else { char t[64] = {}; const int pid = atoi(name.c_str() + 7); if (pread(fd, t, sizeof t - 1, 0) > 0) { add(std::max(0.0, atof(t)), pid); known.push_back(pid); } }
        close(fd); }
    // engines without a promise: versions before 1.2.0, or a file that somebody cleaned away. What they hold now is what counts
    if (!getenv("ENGINE_ROOM")) { std::vector<pid_t> all(8192); const int n = proc_listallpids(all.data(), (int)(all.size() * sizeof(pid_t)));
        for (int i = 0; i < n; i++) { char name[64] = {}; rusage_info_v2 u; if (std::find(known.begin(), known.end(), all[i]) != known.end() || proc_name(all[i], name, sizeof name) <= 0 || strcmp(name, "engine")) continue; char at[PROC_PIDPATHINFO_MAXSIZE] = {}; const std::string end = "/bin/engine"; const int l = proc_pidpath(all[i], at, sizeof at); if (l < (int)end.size() || end != at + l - end.size()) continue; if (!proc_pid_rusage(all[i], RUSAGE_INFO_V2, (rusage_info_t*)&u) && u.ri_phys_footprint > 1e9) add((double)u.ri_phys_footprint, all[i]); } }
    return o;
}

// What an engine asks for. `rest`: bytes for everything but experts, as measured; `need`: the same as it is promised, never less than the file that is read whole. `each`: bytes of one expert.
// `before`: the number that a Mac with 16 GB takes (or tries to). `few`: the smallest number that is worth starting with. `fixed`: the number is given already, -1 = choose it here.
struct Ask { double rest = 0, need = 0, each = 0; int experts = 0, before = 0, few = 0, fixed = -1; };

// How many experts get a place in memory. A Mac with more than 16 GB gets more, up to Apple's limit for the graphics chip less 8%. How much more depends on what others hold now:
// LEAVE bytes stay free next to what cannot be moved, and everything on the graphics chip together stays below that same limit: other engines, and other programs (what cannot be moved, less MACOS for the system itself).
// Free memory never makes it less than `before`: then take() waits, and says what is wrong. Only beside another engine it may be less, when the old number would not start at all. `own`: the user's limit for the whole engine in bytes, 0 = none.
constexpr double LEAVE = 6e9, MACOS = 3e9;
inline int places(double all, double busy, double others, double limit, const Ask& a, double own) {
    const double most = .92 * limit, left = most - std::max(others, busy - MACOS); auto fit = [&](double bytes, double rest) { return std::max(0.0, (bytes - rest) / a.each); };
    const int top = (int)std::min((double)a.experts, fit(most, a.rest)), low = std::min(a.before, top); int n = low;
    if (top > a.before * 1.02) {      // a Mac with 16 GB stays exactly as it was
        n = (int)std::clamp(fit(std::min(all - busy - LEAVE, left), a.need), (double)low, (double)top);
        if (others > 0 && others + a.need + n * a.each > limit) if (const int less = (int)std::min((double)low, fit(left, a.need)); less >= a.few) n = less; }
    return own > 0 ? std::min(n, (int)fit(own, a.need)) : n; }
inline double wish() { const char* s = getenv("ENGINE_MEMORY"); if (!s || !*s) return 0; char* end; const double g = strtod(s, &end); if (*end || !(g > 0)) die("ENGINE_MEMORY must be a number of GB, for example 20"); return g * 1e9; }
// The number when nothing else is open.
inline int full(const Ask& a, double limit) { return a.fixed >= 0 ? a.fixed : places(1e15, 0, 0, limit, a, wish()); }

// Chooses the number of experts and promises the memory for as long as this program lives, in one step: no other engine can come in between. Returns the number. `limit`: for all engines together.
// An engine that just stopped gives its memory back after some seconds. So while more keeps coming free this waits, and also when there is no room at all.
inline int take(const Ask& a, double limit, double all = physical()) {
    const std::string dir = folder(); const double own = a.fixed >= 0 ? 0 : wish(), patience = getenv("ENGINE_PATIENCE") ? atof(getenv("ENGINE_PATIENCE")) : 30; const int whole = full(a, limit); double least = 1e18, since = 0, blocked = 0; bool told = false; auto shout = [&] { if (dir != "/dev/null") fprintf(stderr, "warning: cannot write in %s (%s): do not start a second engine\n", dir.c_str(), strerror(errno)); };      // a full disk is no reason not to start
    for (double waited = 0;; waited += .2, usleep(200000)) {
        const int gate = gateway(dir + "/gate"); if (gate < 0) { if (!waited) shout(); } else { while (flock(gate, LOCK_EX) && errno == EINTR) {} }
        const Others o = others(dir); const double busy = wired(); const int n = a.fixed >= 0 ? a.fixed : places(all, busy, o.bytes, limit, a, own); const double need = a.need + n * a.each;
        const bool engines = o.bytes > 0 && o.bytes + need > limit, rest = all > 0 && busy + need > all;
        if (busy + o.bytes < least - 1e8) { least = busy + o.bytes; since = waited; }
        if (engines || rest) blocked = waited;
        const bool settled = n >= whole || waited - blocked >= 15 || waited - since > (o.bytes > 0 ? 3 : 1.5);      // most Macs: at once
        if (!engines && !rest && settled) {
            const std::string mine = dir + "/engine-" + std::to_string(getpid()) + "-" + std::to_string(getuid()); unlink(mine.c_str()); const int fd = open(mine.c_str(), O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0644); if (fd >= 0) fchmod(fd, 0644); char t[64]; const int l = snprintf(t, sizeof t, "%.0f\n", need);
            if (fd < 0 || flock(fd, LOCK_EX | LOCK_NB) || write(fd, t, l) != l) shout();
            if (gate >= 0) close(gate); if (told) printf("waited %.0f s for memory\n", waited); return n;      // fd stays open: that is the promise
        }
        if (gate >= 0) close(gate); if (!engines && !rest) continue; char t[500];
        if (waited >= patience) {
            if (engines) snprintf(t, sizeof t, "not enough memory: another Onylith engine (process %d) is running. This one needs %.1f GB, the other has %.1f GB, and together they may use %.1f GB. Close the other one first: the app, or the terminal where it runs%s", o.pid, need / 1e9, o.bytes / 1e9, limit / 1e9, all > 20e9 ? ". Or give the first one less: ENGINE_MEMORY, see \"Memory\" in the manual" : "");
            else snprintf(t, sizeof t, "not enough memory: this model needs %.1f GB, and other programs hold %.1f of the %.1f GB of this Mac in a way that cannot be moved. Close other AI programs (such as Ollama or LM Studio), or restart the Mac", need / 1e9, busy / 1e9, all / 1e9);
            die(t); }
        if (!told) { told = true; printf("waiting for memory of %s\n", engines ? "another engine" : "another program"); fflush(stdout); }
    }
}
}
