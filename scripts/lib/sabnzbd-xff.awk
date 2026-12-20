# Turns on SABnzbd's verify_xff_header and adds one proxy address to
# xff_trusted_hosts, in the [misc] section of sabnzbd.ini. Every other line is
# printed as it was. A key missing from [misc] is added at the end of it.
#
# Used by configure-apps.sh, which runs it with SABnzbd stopped: both settings
# are protected, so SABnzbd's API won't change them.
#
#   awk -v ip=172.20.0.2 -f sabnzbd-xff.awk sabnzbd.ini > new.ini
#
# Generated with LLM assistance and reviewed by a human. Read it before you
# run it.

function add_missing() {
    if (!verify_seen) print "verify_xff_header = 1"
    if (!hosts_seen) print "xff_trusted_hosts = " ip ","
    verify_seen = hosts_seen = 1
}

/^\[/ {
    if (in_misc) add_missing()
    in_misc = ($0 == "[misc]")
}

in_misc && /^verify_xff_header[ \t]*=/ {
    print "verify_xff_header = 1"
    verify_seen = 1
    next
}

in_misc && /^xff_trusted_hosts[ \t]*=/ {
    value = $0
    sub(/^[^=]*=[ \t]*/, "", value)
    n = split(value, hosts, /[ \t,]+/)
    list = ""
    listed = 0
    for (i = 1; i <= n; i++) {
        if (hosts[i] == "") continue
        list = list hosts[i] ","
        if (hosts[i] == ip) listed = 1
    }
    if (!listed) list = list ip ","
    print "xff_trusted_hosts = " list
    hosts_seen = 1
    next
}

{ print }

END { if (in_misc) add_missing() }
