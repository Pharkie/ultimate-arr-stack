#!/usr/bin/env python3
"""Architecture checks on the RENDERED compose model, for tests/compose-validation.bats
and tests/compose-rules.bats.

⚠️  This script was generated with LLM assistance and human-reviewed.
    Read and understand it before running. Do not execute scripts you
    don't understand on your system. It only runs `docker compose config`,
    which reads files and starts nothing, and prints what it finds.

Usage:
    compose-architecture.py clients      --env-file ENV FILE...
    compose-architecture.py project-name --env-file ENV --expect FILE=NAME... FILE...
    compose-architecture.py network      --env-file ENV --subnet CIDR
                                         --ip-range CIDR --gateway IP FILE...
    compose-architecture.py killswitch   --env-file ENV FILE...
    compose-architecture.py ports        --env-file ENV --allow SERVICE:PORT/PROTO... FILE...
    compose-architecture.py healthchecks --env-file ENV --without SERVICE... FILE...

Each FILE is rendered on its own with
    docker compose -f FILE --env-file ENV --profile '*' config --format json
and the checks read that JSON. The YAML text is the wrong thing to read:
anchors, merge keys (`<<: *x`) and variables hide what a service really
gets, and a service behind a `profiles:` entry is missing from any render
that does not ask for every profile.

Output is one line per finding:
    OK   <file>: ...    checked and right
    FAIL <file>: ...    a rule is broken
Exit 0 when nothing failed, 1 when a rule is broken, 2 when a file could
not be rendered or the arguments are wrong: a file that cannot be rendered
is never a pass. Each check also FAILs when it finds nothing to check, so
an empty input cannot look like a clean one.

THE RULES

clients: every BitTorrent/Usenet download client runs inside gluetun's
  network namespace (network_mode service:gluetun or container:gluetun),
  so its traffic can only leave through the VPN. A client is recognised by
  service name (the ones this stack ships) or by image, so a client added
  under a new name is still caught. Image matching uses whole tokens of the
  repository basename, and a sidecar token (exporter, ...) disqualifies it:
  sabnzbd-exporter reads SABnzbd's API over the bridge and carries no
  download traffic.

project-name: every file pins a top-level `name:` and it is the one the
  caller expects. The rendered model always HAS a name: without the key,
  compose takes it from the project directory, and the documented deploy
  directory is /volume1/docker/arr-stack, so a file that lost its pin still
  renders `arr-stack` there. This check renders against an empty directory
  whose name no file would pin, so a missing pin shows up as that name
  wherever the checkout lives. COMPOSE_PROJECT_NAME (and the other COMPOSE_*
  overrides) are removed from compose's environment, since they beat the key.

network: the network named NAME (default arr-stack) is defined, by at least
  one file that does not declare it external, with exactly the given subnet,
  dynamic ip_range and gateway; and every static ipv4_address on it lies in
  the subnet but outside the ip_range, where Docker never hands addresses
  out dynamically (CLAUDE.md, "Cross-Stack": gluetun's reserved 172.20.0.3).

killswitch: gluetun's firewall is what stops traffic leaving outside the
  tunnel. The gluetun service does not turn it off, and
  FIREWALL_OUTBOUND_SUBNETS, the ranges it lets past the tunnel, names
  private ranges only: 0.0.0.0/0 there is no killswitch at all.

ports: the published host ports are exactly the allowed ones, so a new way
  into the NAS is a line someone wrote down on purpose. An allowed port that
  nothing publishes fails too, or the list would go stale.

healthchecks: every service has a healthcheck that is not disabled, bar the
  named ones; naming one that has a healthcheck, or does not exist, fails.
"""

import argparse
import ipaddress
import json
import os
import re
import subprocess
import sys
import tempfile

GLUETUN_MODES = ("service:gluetun", "container:gluetun")

# The clients this stack ships, matched by service name. This catches one
# whose image was swapped for something the token list below does not know.
NAMED_CLIENTS = frozenset({"qbittorrent", "sabnzbd"})

# Whole tokens of an image's repository basename that mark a download client:
# linuxserver/qbittorrent, qbittorrentofficial/qbittorrent-nox,
# crazymax/rtorrent-rutorrent. Whole tokens only, so qbit_manage (which just
# talks to qBittorrent's API) is not one.
CLIENT_IMAGE_TOKENS = frozenset({
    "qbittorrent", "transmission", "deluge", "rtorrent", "rutorrent",
    "aria2", "sabnzbd", "nzbget",
})

# Tokens that mark a sidecar built around a client rather than the client.
SIDECAR_IMAGE_TOKENS = frozenset({"exporter", "prometheus", "metrics"})

# Environment that would override what the files say.
OVERRIDING_ENV = ("COMPOSE_PROJECT_NAME", "COMPOSE_PROFILES", "COMPOSE_FILE",
                  "COMPOSE_ENV_FILES")

# The project directory used by the project-name check. No compose file here
# pins this name, so seeing it means compose fell back to the directory.
UNPINNED_SENTINEL = "no-project-name-pinned"


class RenderError(Exception):
    pass


def render(path, env_file, project_dir=None):
    """Return the compose model for one file, as `docker compose config` sees it."""
    env = {k: v for k, v in os.environ.items() if k not in OVERRIDING_ENV}
    cmd = ["docker", "compose"]
    if project_dir:
        cmd += ["--project-directory", project_dir]
    cmd += ["-f", path, "--env-file", env_file, "--profile", "*",
            "config", "--format", "json"]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, env=env,
                              check=False)
    except OSError as exc:
        raise RenderError("cannot run docker compose: %s" % exc)
    if proc.returncode != 0:
        raise RenderError("%s: docker compose config failed (exit %d): %s"
                          % (path, proc.returncode, proc.stderr.strip()))
    try:
        model = json.loads(proc.stdout)
    except ValueError as exc:
        raise RenderError("%s: docker compose config printed no JSON: %s"
                          % (path, exc))
    if not isinstance(model, dict):
        raise RenderError("%s: rendered model is not an object" % path)
    return model


def label(path):
    return os.path.basename(path)


def image_tokens(image):
    ref = image.split("@", 1)[0]        # drop a digest
    base = ref.rsplit("/", 1)[-1]       # repository basename; a registry:port stays in the prefix
    base = base.split(":", 1)[0]        # drop the tag
    return {t for t in re.split(r"[-_.]", base.lower()) if t}


def client_match(name, image):
    """How a service was recognised as a download client, or [] if it is not one."""
    how = []
    if name in NAMED_CLIENTS:
        how.append("name")
    tokens = image_tokens(image or "")
    if tokens & CLIENT_IMAGE_TOKENS and not tokens & SIDECAR_IMAGE_TOKENS:
        how.append("image")
    return how


def check_clients(files, env_file):
    failures = found = 0
    for path in files:
        services = render(path, env_file).get("services") or {}
        for name in sorted(services):
            svc = services[name] or {}
            how = client_match(name, svc.get("image"))
            if not how:
                continue
            found += 1
            mode = svc.get("network_mode")
            detail = "image %s, matched by %s" % (svc.get("image") or "(none)",
                                                   " and ".join(how))
            if svc.get("profiles"):
                detail += ", profiles: %s" % ",".join(svc["profiles"])
            if mode in GLUETUN_MODES:
                print("OK   %s: download client '%s' runs in gluetun's network "
                      "namespace (%s; %s)" % (label(path), name, mode, detail))
            else:
                failures += 1
                shown = "'%s'" % mode if mode else "not set"
                print("FAIL %s: download client '%s' is outside gluetun's network "
                      "namespace: network_mode is %s, want service:gluetun or "
                      "container:gluetun (%s)" % (label(path), name, shown, detail))
    if not found:
        failures += 1
        print("FAIL no download client found in any file, so nothing was checked")
    return failures


def check_project_names(files, env_file, expected):
    failures = 0
    with tempfile.TemporaryDirectory() as tmp:
        sentinel_dir = os.path.join(tmp, UNPINNED_SENTINEL)
        os.mkdir(sentinel_dir)
        for path in files:
            name = render(path, env_file, project_dir=sentinel_dir).get("name")
            want = expected.get(label(path))
            if not name or name == UNPINNED_SENTINEL:
                failures += 1
                print("FAIL %s: no top-level project `name:`, so compose takes "
                      "the name from the deploy directory" % label(path))
            elif want is None:
                failures += 1
                print("FAIL %s: pins project name '%s' but no expected name is "
                      "recorded for this file" % (label(path), name))
            elif name != want:
                failures += 1
                print("FAIL %s: project name is '%s', expected '%s'"
                      % (label(path), name, want))
            else:
                print("OK   %s: pins project name '%s'" % (label(path), name))
    return failures


def check_network(files, env_file, net_name, want):
    subnet = ipaddress.ip_network(want["subnet"])
    dynamic = ipaddress.ip_network(want["ip_range"])
    failures = defined = 0
    for path in files:
        model = render(path, env_file)
        networks = model.get("networks") or {}
        keys = [k for k, n in networks.items() if (n or {}).get("name") == net_name]
        for key in keys:
            net = networks[key]
            if net.get("external"):
                continue
            defined += 1
            configs = (net.get("ipam") or {}).get("config") or []
            if len(configs) != 1:
                failures += 1
                print("FAIL %s: the %s network has %d ipam config entries, "
                      "expected exactly 1" % (label(path), net_name, len(configs)))
                continue
            bad = 0
            for field in ("subnet", "ip_range", "gateway"):
                got = configs[0].get(field)
                if got is None:
                    bad += 1
                    print("FAIL %s: the %s network's %s is missing, expected '%s'"
                          % (label(path), net_name, field, want[field]))
                elif got != want[field]:
                    bad += 1
                    print("FAIL %s: the %s network's %s is '%s', expected '%s'"
                          % (label(path), net_name, field, got, want[field]))
            failures += bad
            if not bad:
                print("OK   %s: the %s network is pinned (subnet %s, ip_range %s, "
                      "gateway %s)" % (label(path), net_name, want["subnet"],
                                       want["ip_range"], want["gateway"]))
        services = model.get("services") or {}
        for sname in sorted(services):
            attached = (services[sname] or {}).get("networks") or {}
            for key in keys:
                ip = (attached.get(key) or {}).get("ipv4_address")
                if not ip:
                    continue
                addr = ipaddress.ip_address(ip)
                if addr not in subnet:
                    failures += 1
                    print("FAIL %s: service '%s' has static IP %s, outside the %s "
                          "subnet %s" % (label(path), sname, ip, net_name, subnet))
                elif addr in dynamic:
                    failures += 1
                    print("FAIL %s: service '%s' has static IP %s inside the dynamic "
                          "ip_range %s, where Docker can hand it to another "
                          "container first" % (label(path), sname, ip, dynamic))
                else:
                    print("OK   %s: service '%s' has static IP %s, outside the "
                          "dynamic ip_range" % (label(path), sname, ip))
    if not defined:
        failures += 1
        print("FAIL no file defines the %s network (only external references), "
              "so nothing was checked" % net_name)
    return failures


def environment(svc):
    env = svc.get("environment") or {}
    if isinstance(env, list):
        env = dict(e.partition("=")[::2] for e in env)
    return env


def check_killswitch(files, env_file):
    failures = found = 0
    for path in files:
        svc = (render(path, env_file).get("services") or {}).get("gluetun")
        if svc is None:
            continue
        found += 1
        env = environment(svc)
        bad = []
        # The switch in v3.41, and the name it had before (settings/firewall.go).
        # The image sets it to on, so there is no reason to mention either.
        for key in ("FIREWALL_ENABLED_DISABLING_IT_SHOOTS_YOU_IN_YOUR_FOOT", "FIREWALL"):
            switch = env.get(key)
            if switch is not None and str(switch).strip().lower() != "on":
                bad.append("%s is '%s', want on: anything else can turn the "
                           "killswitch off" % (key, switch))
        # FIREWALL_OUTBOUND_SUBNETS has had an older spelling, EXTRA_SUBNETS
        for key in ("FIREWALL_OUTBOUND_SUBNETS", "EXTRA_SUBNETS"):
            for item in filter(None, (i.strip() for i in str(env.get(key) or "").split(","))):
                net = ipaddress.ip_network(item, strict=False)
                if not net.is_private:
                    bad.append("%s lets %s past the tunnel, and it is not a "
                               "private range" % (key, item))
        failures += len(bad)
        for line in bad:
            print("FAIL %s: gluetun: %s" % (label(path), line))
        if not bad:
            print("OK   %s: gluetun's killswitch is on" % label(path))
    if not found:
        failures += 1
        print("FAIL no gluetun service found, so nothing was checked")
    return failures


def check_ports(files, env_file, allowed):
    failures = 0
    published = {}
    for path in files:
        for name, svc in sorted((render(path, env_file).get("services") or {}).items()):
            for port in (svc or {}).get("ports") or []:
                key = "%s:%s/%s" % (name, port.get("published") or "random",
                                    port.get("protocol", "tcp"))
                published[key] = label(path)
    for key in sorted(set(published) - set(allowed)):
        failures += 1
        print("FAIL %s: publishes %s, which is not an allowed port" % (published[key], key))
    for key in sorted(set(allowed) - set(published)):
        failures += 1
        print("FAIL allowed port %s is published by nothing" % key)
    if not failures:
        print("OK   %d published ports, all allowed" % len(published))
    return failures


def check_healthchecks(files, env_file, without):
    failures = checked = 0
    unused = set(without)
    for path in files:
        for name, svc in sorted((render(path, env_file).get("services") or {}).items()):
            health = (svc or {}).get("healthcheck") or {}
            has = bool(health.get("test")) and not health.get("disable") \
                and health["test"][0] != "NONE"
            checked += 1
            if not has and name not in without:
                failures += 1
                print("FAIL %s: service '%s' has no healthcheck" % (label(path), name))
            if not has:
                unused.discard(name)
    for name in sorted(unused):
        failures += 1
        print("FAIL '%s' is listed as having no healthcheck, but it has one or "
              "does not exist" % name)
    if not checked:
        failures += 1
        print("FAIL no service found, so nothing was checked")
    if not failures:
        print("OK   %d services, %d without a healthcheck by choice"
              % (checked, len(without)))
    return failures


def parse_expect(values):
    expected = {}
    for item in values:
        fname, sep, name = item.partition("=")
        if not sep or not fname or not name:
            raise ValueError("--expect wants FILE=NAME, got %r" % item)
        expected[fname] = name
    return expected


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="check")
    sub.required = True

    p = sub.add_parser("clients")
    p.add_argument("--env-file", required=True)
    p.add_argument("files", nargs="+")

    p = sub.add_parser("project-name")
    p.add_argument("--env-file", required=True)
    p.add_argument("--expect", action="append", default=[], metavar="FILE=NAME")
    p.add_argument("files", nargs="+")

    p = sub.add_parser("network")
    p.add_argument("--env-file", required=True)
    p.add_argument("--name", default="arr-stack")
    p.add_argument("--subnet", required=True)
    p.add_argument("--ip-range", required=True)
    p.add_argument("--gateway", required=True)
    p.add_argument("files", nargs="+")

    p = sub.add_parser("killswitch")
    p.add_argument("--env-file", required=True)
    p.add_argument("files", nargs="+")

    p = sub.add_parser("ports")
    p.add_argument("--env-file", required=True)
    p.add_argument("--allow", action="append", default=[], metavar="SERVICE:PORT/PROTO")
    p.add_argument("files", nargs="+")

    p = sub.add_parser("healthchecks")
    p.add_argument("--env-file", required=True)
    p.add_argument("--without", action="append", default=[], metavar="SERVICE")
    p.add_argument("files", nargs="+")

    args = parser.parse_args(argv)
    try:
        if args.check == "clients":
            failures = check_clients(args.files, args.env_file)
        elif args.check == "project-name":
            failures = check_project_names(args.files, args.env_file,
                                           parse_expect(args.expect))
        elif args.check == "killswitch":
            failures = check_killswitch(args.files, args.env_file)
        elif args.check == "ports":
            failures = check_ports(args.files, args.env_file, args.allow)
        elif args.check == "healthchecks":
            failures = check_healthchecks(args.files, args.env_file, args.without)
        else:
            want = {"subnet": args.subnet, "ip_range": args.ip_range,
                    "gateway": args.gateway}
            failures = check_network(args.files, args.env_file, args.name, want)
    except (RenderError, ValueError) as exc:
        sys.stdout.flush()
        print("ERROR %s" % exc, file=sys.stderr)
        return 2
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
