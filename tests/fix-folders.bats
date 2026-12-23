#!/usr/bin/env bats
# Unit tests for scripts/fix-sonarr-folders.sh and fix-radarr-paths.sh against
# a small fake API. --apply used to change nothing, and the folder names were
# worked out in the script, wrongly for a title that already has a year.
#
# The scripts talk to fixed ports, so each test runs a copy pointed at the
# fake API's own free port.

setup() {
    load helpers/setup
    command -v python3 >/dev/null || skip "python3 not installed"
    STACK="$BATS_TEST_TMPDIR/stack"
    mkdir -p "$STACK/scripts" "$BATS_TEST_TMPDIR/data/media/movies"
    printf 'SONARR_API_KEY="EXAMPLEKEY"\nRADARR_API_KEY=EXAMPLEKEY\nMEDIA_ROOT=%s\n' \
        "$BATS_TEST_TMPDIR/data" > "$STACK/.env"
    cat > "$BATS_TEST_TMPDIR/api.py" <<'PY'
# api.py SCRIPT ARGS...: serve the fake API while the script runs against it.
# Changes the script makes are printed as "PUT <path> <new folder>".
import http.server, json, os, subprocess, sys, threading
SERIES = [
    {"id": 1, "title": "Castle (2009)", "year": 2009, "tvdbId": 11, "rootFolderPath": "/data/media/tv/",
     "path": "/data/media/tv/Castle (2009) [tvdbid-11]"},
    {"id": 2, "title": "What If...?", "year": 2021, "tvdbId": 22, "rootFolderPath": "/data/media/tv/",
     "path": "/data/media/tv/What If"},
]
FOLDERS = {"1": "Castle (2009) [tvdbid-11]", "2": "What If... (2021) [tvdbid-22]"}
MOVIES = [
    {"id": 1, "title": "ハッシュ", "year": 2001, "hasFile": False, "path": "/data/media/movies/ハッシュ (2001)"},
    {"id": 2, "title": "Amélie", "year": 2001, "hasFile": False, "path": "/data/media/movies/Amélie (2001)"},
]
writes = []
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self, body, code=200):
        self.send_response(code); self.end_headers(); self.wfile.write(json.dumps(body).encode())
    def do_GET(self):
        p = self.path.split("?")[0]
        if p.endswith("/config/naming"): return self.answer({"seriesFolderFormat": "{Series TitleYear} [tvdbid-{TvdbId}]"})
        if p.endswith("/folder"):
            i = p.split("/")[-2]
            return self.answer({"folder": FOLDERS[i]}) if os.environ.get("NO_FOLDER") != i else self.answer({}, 500)
        if p.endswith("/series"): return self.answer(SERIES)
        if p.endswith("/movie"): return self.answer(MOVIES)
        self.answer({}, 404)
    def do_PUT(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        move = " moveFiles" if "moveFiles=true" in self.path else ""
        writes.append("PUT %s%s %s" % (self.path.split("?")[0], move, body["path"]))
        self.answer(body, 202)
    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"])); self.answer({"id": 1}, 201)
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
port = str(srv.server_port)
src = open(sys.argv[1]).read().replace("localhost:8989", "127.0.0.1:" + port)
src = src.replace("localhost:7878", "127.0.0.1:" + port).replace("127.0.0.1:7878", "127.0.0.1:" + port)
copy = os.path.join(sys.argv[2], "scripts", os.path.basename(sys.argv[1]))
open(copy, "w").write(src)
r = subprocess.run(["bash", copy] + sys.argv[3:])
print("\n".join(writes) or "NO WRITES", flush=True)
sys.exit(r.returncode)
PY
}

with_api() { run python3 "$BATS_TEST_TMPDIR/api.py" "$REPO_ROOT/scripts/$1" "$STACK" "${@:2}"; }

@test "fix-sonarr-folders: the default is a dry run that changes nothing" {
    with_api fix-sonarr-folders.sh
    assert_success
    assert_output --partial "Would rename: What If"
    assert_output --partial "1 to rename, 1 already correct"
    assert_output --partial "NO WRITES"
}

@test "fix-sonarr-folders: --apply renames to Sonarr's own folder name, and only what differs" {
    with_api fix-sonarr-folders.sh --apply
    assert_success
    assert_output --partial "PUT /api/v3/series/2 moveFiles /data/media/tv/What If... (2021) [tvdbid-22]"
    refute_output --partial "PUT /api/v3/series/1"
    assert_output --partial "1 renamed, 1 already correct, 0 errors"
}

@test "fix-sonarr-folders: a series Sonarr gives no folder name for is left alone, and exit 1" {
    export NO_FOLDER=2
    with_api fix-sonarr-folders.sh --apply
    [ "$status" -eq 1 ]
    assert_output --partial "NO WRITES"
}

@test "fix-radarr-paths: a film in another alphabet is never matched on its year alone" {
    mkdir -p "$BATS_TEST_TMPDIR/data/media/movies/千と千尋 (2001)" "$BATS_TEST_TMPDIR/data/media/movies/Amelie (2001)"
    with_api fix-radarr-paths.sh
    assert_success
    assert_output --partial "PUT /api/v3/movie/2 /data/media/movies/Amelie (2001)"
    refute_output --partial "PUT /api/v3/movie/1"
}

@test "both say so when .env has no API key" {
    printf '# SONARR_API_KEY=\nMEDIA_ROOT=/x\n' > "$STACK/.env"
    cp "$REPO_ROOT"/scripts/fix-*.sh "$STACK/scripts/"
    run "$STACK/scripts/fix-sonarr-folders.sh"
    [ "$status" -eq 1 ]
    assert_output --partial "SONARR_API_KEY not found"
    run "$STACK/scripts/fix-radarr-paths.sh"
    [ "$status" -eq 1 ]
    assert_output --partial "RADARR_API_KEY not found"
}
