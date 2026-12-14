#!/usr/bin/env bash
# Runs the UI tests against the local Jellyfin test server (and Emby, when .env.emby exists),
# one test class at a time on each of a pool of tvOS simulators, then exports the screenshots
# the tests take to build/ui-tests/screenshots/.
#   scripts/ui-test.sh                         # every UI test class but OwnerSmoke and Perf (see their scripts)
#   scripts/ui-test.sh PlayerUITests LookUITests/testCustomPresetPersists
#   scripts/ui-test.sh -only-testing:ZenMediaUITests/BrowseUITests/testQuickConnectSignIn
#   scripts/ui-test.sh --changed               # the classes the changes since origin/main touch (--changed=<ref>)
#   ZEN_UI_WORKERS=1 scripts/ui-test.sh        # one simulator; the default is 4
# The app and tests build once (build-for-testing) and rebuild only when App/, Packages/ZenKit/,
# UITests/, project.yml or Config/ change; delete build/ui-test-build.sha to force a build. The
# simulators ("$ZEN_UI_SIM", "$ZEN_UI_SIM 2", ...) stay booted between runs; tests reset the app
# with -reset. Each worker signs in as a Jellyfin user of its own (zen-wN from up.sh's .env.wN,
# leased so that runs from other checkouts take others), so tests that change watched state or
# resume points never meet. The tests that change data every user sees (a movie's TMDB id,
# Seerr requests; see SHARED) run one after the other, as zen, one run at a time.
set -euo pipefail
# Bash reads a script as it runs it; the braces make it read this one whole first, so editing
# it in a worktree never changes a run already going.
{
cd "$(dirname "$0")/.."

SIM_NAME="${ZEN_UI_SIM:-Zen ATV UI}"
WORKERS=${ZEN_UI_WORKERS:-4}
SERVER=scripts/test-server
OUT=build/ui-tests
# The tests that change data every user sees (Plain MP4's TMDB id, which marks a Discover title
# as in the library, and Seerr requests, which only an admin like zen can clear): one job, as zen,
# one run at a time. Seerr takes any Jellyfin user, so other Seerr tests run on workers.
SHARED="DiscoverUITests HeroUITests/testTrendingTitlesTakeTurnsAndOpen"
[[ -f $SERVER/.env ]] || { echo "no $SERVER/.env; run scripts/test-server/up.sh" >&2; exit 1; }
started=$SECONDS

# The test classes worth running for the files changed since <ref>: the change's own tests,
# the tests of the screens a source file draws, or every class for shared code.
changed_classes() { # ref
  local file
  { git diff --name-only "$(git merge-base HEAD "$1")"; git ls-files -o --exclude-standard; } | sort -u |
    while read -r file; do
      case $file in
        UITests/*UITests.swift) basename "$file" .swift ;;
        App/Sources/Player/* | App/Sources/PlaybackCoordinator.swift | Packages/ZenKit/Sources/ZenPlayer/*)
          echo PlayerUITests BrowseUITests ;;
        App/Sources/Discover/* | App/Sources/Search/* | App/Sources/Addons/* | \
          Packages/ZenKit/Sources/SeerrKit/* | Packages/ZenKit/Sources/AddonKit/* | Packages/ZenKit/Sources/ZenDiscover/*)
          echo DiscoverUITests HeroUITests LibrarySectionsUITests ;;
        App/Sources/Setup/* | App/Sources/AppModel.swift | Packages/ZenKit/Sources/MediaBrowserKit/*)
          echo BrowseUITests EmbyUITests ;;
        Packages/ZenKit/Sources/EmbyKit/*) echo EmbyUITests ;;
        App/Sources/Browse/Details* | App/Sources/Browse/Cards.swift) echo DetailsUITests DetailsActionsUITests LookUITests ;;
        App/Sources/Browse/HomeView.swift | App/Sources/Browse/HeroBanner.swift) echo BrowseUITests LookUITests HeroUITests ;;
        App/Sources/Browse/LookSettings.swift | App/Sources/Shared/LookViews.swift | App/Sources/Shared/Theme.swift | \
          Packages/ZenKit/Sources/ZenLook/*) echo LookUITests DetailsUITests HeroUITests ;;
        App/Sources/Browse/LibraryGridView.swift | App/Sources/Browse/LibraryView.swift | App/Sources/Browse/LetterRail.swift | \
          App/Sources/Browse/PosterGrid.swift) echo BrowseUITests LookUITests LibrarySectionsUITests ;;
        App/Sources/Browse/SettingsView.swift | App/Sources/Settings/*) echo LookUITests EmbyUITests DiscoverUITests LibrarySectionsUITests NavigationUITests TopBarUITests ;;
        App/* | Packages/ZenKit/Sources/* | Packages/ZenKit/Package.* | UITests/* | project.yml | Config/* | \
          scripts/ui-test.sh | scripts/test-server/up.sh) echo "${ALL[@]}" ;;
      esac
    done | tr ' ' '\n' | sort -u | { grep -Fx -f <(printf '%s\n' "${ALL[@]}") || true; }
}

# Every class but OwnerSmoke and Perf, which need their own scripts and skip without them.
ALL=()
for file in UITests/*UITests.swift; do
  class=$(basename "$file" .swift)
  [[ $class == OwnerSmokeUITests || $class == PerfUITests ]] || ALL+=("$class")
done

# Test selection: class names, Class/test or -only-testing:ZenMediaUITests/Class[/test].
SELECTION=()
for arg in "$@"; do
  # shellcheck disable=SC2207 # class names have no spaces; macOS bash 3.2 has no mapfile
  case $arg in
    --changed) SELECTION+=($(changed_classes origin/main)) ;;
    --changed=*) SELECTION+=($(changed_classes "${arg#--changed=}")) ;;
    -only-testing:ZenMediaUITests/*) SELECTION+=("${arg#-only-testing:ZenMediaUITests/}") ;;
    -only-testing:ZenMediaUITests) ;;
    -*) echo "unknown option $arg" >&2; exit 2 ;;
    *) SELECTION+=("$arg") ;;
  esac
done
[[ $# -gt 0 ]] || SELECTION=("${ALL[@]}")
if [[ ${#SELECTION[@]} -eq 0 ]]; then echo "no UI tests to run for these changes"; exit 0; fi
echo "ui-test: ${SELECTION[*]}"

# 1. Build once: build-for-testing, skipped while the sources hash to what the last build saw.
STAMP=build/ui-test-build.sha
hash=$(git ls-files -z -co --exclude-standard -- App Packages/ZenKit/Sources 'Packages/ZenKit/Package.*' UITests project.yml Config |
  xargs -0 shasum | sort | shasum | cut -d' ' -f1)
# shellcheck disable=SC2012 # newest by mtime; the names are ours
XCTESTRUN=$(ls -t build/DerivedData/Build/Products/ZenMedia_*.xctestrun 2>/dev/null | head -1 || true)
mkdir -p build
if [[ -n $XCTESTRUN && "$(cat $STAMP 2>/dev/null)" == "$hash" ]]; then
  echo "ui-test: build unchanged"
else
  xcodegen generate --quiet
  xcodebuild -project ZenMedia.xcodeproj -scheme ZenMedia -destination 'generic/platform=tvOS Simulator' \
    -derivedDataPath build/DerivedData build-for-testing >build/ui-test-build.log 2>&1 ||
    { grep -E "error:" build/ui-test-build.log | head -20; echo "build failed: build/ui-test-build.log" >&2; exit 1; }
  echo "$hash" >$STAMP
  # shellcheck disable=SC2012
  XCTESTRUN=$(ls -t build/DerivedData/Build/Products/ZenMedia_*.xctestrun | head -1)
  echo "ui-test: built in $((SECONDS - started)) s"
fi
built=$SECONDS

# 2. Workers: each needs its own user from up.sh; without them, one worker as zen. No more than
# one per class, plus one for the shared job.
[[ -f $SERVER/.env.w1 ]] || { WORKERS=1; echo "ui-test: no $SERVER/.env.w1, so one worker as zen; run up.sh for more"; }
classes=$(printf '%s\n' "${SELECTION[@]}" | cut -d/ -f1 | sort -u | wc -l)
((WORKERS > classes + 1)) && WORKERS=$((classes + 1))

# 3. The simulator pool: created once, kept booted.
UDIDS=()
devices=$(xcrun simctl list devices available -j)
for ((n = 1; n <= WORKERS; n++)); do
  name=$SIM_NAME
  ((n > 1)) && name="$SIM_NAME $n"
  udid=$(python3 -c "import json,sys; print(next((d['udid'] for r in json.load(sys.stdin)['devices'].values() for d in r if d['name']==sys.argv[1]), ''))" "$name" <<<"$devices")
  [[ -n $udid ]] || udid=$(xcrun simctl create "$name" com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-4K)
  xcrun simctl boot "$udid" 2>/dev/null || true
  UDIDS+=("$udid")
done
for udid in "${UDIDS[@]}"; do xcrun simctl bootstatus "$udid" -b >/dev/null; done
pooled=$SECONDS

rm -rf "$OUT"
mkdir -p "$OUT/logs" "$OUT/results"

# The fake Stremio addon DiscoverUITests installs, unless one already answers. Like the test
# servers it keeps running after the run, since runs from other checkouts use the same port.
# Those tests also need Seerr (scripts/test-server/seerr-up.sh) and skip without it.
ADDON=http://127.0.0.1:7010/manifest.json
if ! curl -fsS -o /dev/null "$ADDON" 2>/dev/null; then
  nohup python3 -I scripts/test-server/fake-addon.py >build/fake-addon.log 2>&1 &
  disown
  for _ in {1..50}; do curl -fsS -o /dev/null "$ADDON" 2>/dev/null && break; sleep 0.1; done
fi
# The Radarr and Sonarr seerr-up.sh adds to Seerr, for the request sheet's profiles and folders.
ARR=http://127.0.0.1:7020/radarr/api/v3/system/status
if ! curl -fsS -o /dev/null "$ARR" 2>/dev/null; then
  nohup python3 -I scripts/test-server/fake-arr.py >build/fake-arr.log 2>&1 &
  disown
  for _ in {1..50}; do curl -fsS -o /dev/null "$ARR" 2>/dev/null && break; sleep 0.1; done
fi

# 4. Jobs: one per class, and one for the shared tests. Workers take the longest job left (by the
# last run's times), one at a time. xcodebuild hands TEST_RUNNER_<name> to the test process as
# <name>: the worker's user, or zen for the shared job.
status=0
python3 - "$XCTESTRUN" "$OUT" "$SERVER" "$SHARED" "${UDIDS[@]}" -- "${SELECTION[@]}" <<'PY' || status=$?
import glob, json, os, queue, re, shutil, subprocess, sys, threading, time, urllib.request
xctestrun, out, server, shared, *rest = sys.argv[1:]
sep = rest.index("--")
udids, selection = rest[:sep], rest[sep + 1:]
shared = shared.split()

# Job name -> (-only-testing, -skip-testing) selectors. A job that ran whole classes has a
# time worth ordering the next run by.
jobs, whole = {}, {}
def add(name, only, skip=(), is_whole=True):
    only_list, skip_list = jobs.setdefault(name, ([], []))
    only_list.extend(only)
    skip_list.extend(skip)
    whole[name] = whole.get(name, True) and is_whole
for sel in selection:
    cls = sel.split("/")[0]
    if sel in shared or cls in shared:
        add("shared", [sel], is_whole="/" not in sel)
    elif "/" in sel:
        add(cls, [sel], is_whole=False)
    else:
        tests = [s for s in shared if s.startswith(cls + "/")]
        add(cls, [cls], tests)
        if tests:
            add("shared", tests)
times_file = "build/ui-test-times.json"
try:
    last = json.load(open(times_file))
except (OSError, ValueError):
    last = {}

def env_file(path):
    if not os.path.exists(path):
        return {}
    return dict(line.strip().split("=", 1) for line in open(path) if "=" in line)

# Leases, host-wide, so runs from other checkouts take other users and never run the shared
# job at the same time: a hard link to a file holding our pid, dropped when the run ends.
LOCKS = "/tmp/zen-ui-test-locks"
os.makedirs(LOCKS, exist_ok=True)
held = []

def lease(name):
    path, mine = f"{LOCKS}/{name}", f"{LOCKS}/{name}.{os.getpid()}"
    with open(mine, "w") as f:
        f.write(str(os.getpid()))
    try:
        for _ in range(2):
            try:
                os.link(mine, path)
                held.append(path)
                return True
            except FileExistsError:
                try:
                    os.kill(int(open(path).read()), 0)
                    return False
                except ProcessLookupError:
                    os.unlink(path)  # its run has ended
                except (OSError, ValueError):
                    return False
        return False
    finally:
        os.unlink(mine)

def wait_for(name, why):
    if not lease(name):
        print(f"waiting for another run's {why}", flush=True)
        while not lease(name):
            time.sleep(2)

# Each worker signs in as a zen-wN no other run holds; without .env.wN files, as zen.
workers = sorted(glob.glob(f"{server}/.env.w*"), key=lambda p: int(p.rsplit("w", 1)[1]))
# Only as many as there are simulators, so other checkouts' runs get the rest.
users = []
for path in workers:
    if len(users) == len(udids):
        break
    if lease(os.path.basename(path).removeprefix(".env.")):
        users.append(path)
if workers and not users:
    print("waiting for another run to free a worker user", flush=True)
    while not users:
        time.sleep(5)
        users = [next((path for path in workers if lease(os.path.basename(path).removeprefix(".env."))), None)]
        users = [path for path in users if path]
if not workers:
    users = [f"{server}/.env"]

# Signing in again from the same device id (an older up.sh in another checkout) ends a token.
def signed_in(path):
    env = env_file(path)
    request = urllib.request.Request(env["JELLYFIN_URL"] + "/Users/Me", headers={"Authorization":
        f'MediaBrowser Client="zen-ui-test", Device="script", DeviceId="zen-ui-test", Version="1", Token="{env["JELLYFIN_TOKEN"]}"'})
    try:
        return urllib.request.urlopen(request, timeout=10).status == 200
    except OSError:
        return False

stale = [p for p in users + [f"{server}/.env"] if not signed_in(p)]
if stale:
    sys.exit(f"the Jellyfin token in {', '.join(stale)} no longer works; run scripts/test-server/up.sh")

pending = queue.Queue()
# Unknown jobs guess 300 s; the shared job, which several classes make, goes first.
for job in sorted(jobs, key=lambda j: -last.get(j, 900 if j == "shared" else 300)):
    pending.put(job)
lock = threading.Lock()
times, failed = {}, []

def run(worker, udid, own_user):
    while True:
        try:
            job = pending.get_nowait()
        except queue.Empty:
            return
        only, skip = jobs[job]
        filters = [f"-only-testing:ZenMediaUITests/{s}" for s in only] + [f"-skip-testing:ZenMediaUITests/{s}" for s in skip]
        if job == "shared":
            wait_for("shared", "shared-data tests")
        user = env_file(f"{server}/.env" if job == "shared" else own_user)
        env = dict(os.environ)
        for key, value in {**env_file(f"{server}/.env.emby"), **user}.items():
            env[f"TEST_RUNNER_{key}"] = value
        name = job
        start = time.monotonic()
        # A simulator can get stuck unable to install the test runner ("Failed to install or launch
        # the test runner"); no test ran, so restart that simulator and try the job once more.
        for attempt in (1, 2):
            if attempt == 2:
                print(f"[w{worker}] {name}: the simulator could not launch the test runner; restarting it and retrying", flush=True)
                subprocess.call(["xcrun", "simctl", "shutdown", udid], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                subprocess.call(["xcrun", "simctl", "bootstatus", udid, "-b"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            shutil.rmtree(f"{out}/results/{name}.xcresult", ignore_errors=True)
            with open(f"{out}/logs/{name}.log", "w") as log:
                code = subprocess.call(
                    ["xcodebuild", "test-without-building", "-xctestrun", xctestrun, "-destination", f"id={udid}",
                     "-resultBundlePath", f"{out}/results/{name}.xcresult", *filters,
                     # A hung test (one stuck in its teardown, say) fails after 5 minutes instead of holding the worker.
                     "-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", "300"],
                    stdout=log, stderr=subprocess.STDOUT, env=env)
            if not (code and "Failed to install or launch the test runner" in open(f"{out}/logs/{name}.log", errors="replace").read()):
                break
        seconds = time.monotonic() - start
        if job == "shared":
            held.remove(f"{LOCKS}/shared")
            os.unlink(f"{LOCKS}/shared")
        lines = [l.rstrip() for l in open(f"{out}/logs/{name}.log", errors="replace")
                 if re.match(r"^Test Case .*(passed|failed|skipped)|.*error:|Executed [0-9]+ test", l) and "BLSXPC" not in l]
        with lock:
            if whole[job]:
                times[job] = seconds
            if code:
                failed.append(name)
            print(f"[w{worker} {user.get('JELLYFIN_USER', '?')}] {name}: {seconds:.0f} s{' FAILED' if code else ''}", flush=True)
            for line in lines:
                print("    " + line, flush=True)

threads = [threading.Thread(target=run, args=(n + 1, udid, user)) for n, (udid, user) in enumerate(zip(udids, users))]
for t in threads:
    t.start()
for t in threads:
    t.join()
for path in held:
    os.unlink(path)
json.dump({**last, **times}, open(times_file, "w"), indent=1)
sys.exit(1 if failed else 0)
PY
tested=$SECONDS

# One result bundle and one log, as a single xcodebuild run leaves them.
# A bundle without Info.plist is one whose xcodebuild was killed.
results=()
for bundle in "$OUT"/results/*.xcresult; do [[ -f $bundle/Info.plist ]] && results+=("$bundle"); done
case ${#results[@]} in
  0) echo "ui-test: no result bundle" >&2; exit 1 ;;
  1) mv "${results[0]}" "$OUT/result.xcresult" ;;
  *) xcrun xcresulttool merge "${results[@]}" --output-path "$OUT/result.xcresult" >/dev/null ;;
esac
cat "$OUT"/logs/*.log >"$OUT/xcodebuild.log"

# Screenshots, named after their attachment.
xcrun xcresulttool export attachments --path "$OUT/result.xcresult" --output-path "$OUT/attachments" >/dev/null
mkdir -p "$OUT/screenshots"
python3 - "$OUT/attachments" "$OUT/screenshots" <<'PY'
import json, os, re, shutil, sys
src, dst = sys.argv[1:]
for test in json.load(open(os.path.join(src, "manifest.json"))):
    for a in test["attachments"]:
        name = a["suggestedHumanReadableName"].rsplit("_", 2)[0]
        # Only the snapshot("name") screenshots; XCTest's own failure attachments stay in the bundle.
        if not re.fullmatch(r"[a-z0-9-]+", name):
            continue
        shutil.copy(os.path.join(src, a["exportedFileName"]), os.path.join(dst, name + ".png"))
        print("screenshot", os.path.join(dst, name + ".png"))
PY
echo "ui-test: $((SECONDS - started)) s: build $((built - started)) s, simulators $((pooled - built)) s," \
  "tests $((tested - pooled)) s on $WORKERS worker(s), results $((SECONDS - tested)) s"
exit $status
}
