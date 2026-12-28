
    BEGIN { pullrefused = (today "" >= refuse "") }
    function normproj(s,   out, i, c) {
        s = tolower(s); out = ""
        for (i = 1; i <= length(s); i++) {
            c = substr(s, i, 1)
            if (c ~ /[a-z0-9_-]/) out = out c
        }
        sub(/^[_-]+/, "", out)
        return out
    }
    function normtag(v,   last) {
        if (v ~ /@/) return v
        last = v
        sub(/^.*\//, "", last)
        if (last !~ /:/) v = v ":latest"
        return v
    }
    function pretty(k,   nf, FL, i, out) {
        nf = split(k, FL, ",")
        out = ""
        for (i = 1; i <= nf; i++) if (FL[i] != "") out = out (out ? " + " : "") FL[i]
        return out
    }
    # One gate run: the services of its files merged in order, the way compose
    # merges them — a later image: wins, a build: anywhere in the set builds.
    function evalset(k,   nf, FL, i, f, ns, SN, j, s, proj, tag, nord, MORD,
                     MSEEN, MTAG, MBUILT, MTSRC, MBSRC, MFLAG, ntag, TSEEN, TORD, TBUILT, TSVC) {
        nf = split(k, FL, ",")
        proj = ""; nord = 0
        for (i = 1; i <= nf; i++) {
            f = FL[i]
            if (f == "") continue
            if (PROJOF[f] != "") proj = PROJOF[f]
            ns = split(FSVCS[f], SN, " ")
            for (j = 1; j <= ns; j++) {
                s = SN[j]
                if (!MSEEN[s]) { MSEEN[s] = 1; MORD[++nord] = s }
                if (SVCTAG[f, s] != "") { MTAG[s] = SVCTAG[f, s]; MTSRC[s] = f ":" SVCLINE[f, s] }
                if (SVCBUILT[f, s] == 1) { MBUILT[s] = 1; MBSRC[s] = f ":" SVCLINE[f, s] }
                if (SVCFLAG[f, s] != "ok") MFLAG[s] = 1
            }
        }
        proj = normproj(proj != "" ? proj : base)
        ntag = 0
        for (i = 1; i <= nord; i++) {
            s = MORD[i]
            tag = MTAG[s]
            # The implicit tag is invented only where the service was read whole:
            # a body or an image this check could not read is already unresolved.
            if (tag == "" && MBUILT[s] && !MFLAG[s]) tag = normtag(proj "-" s)
            if (tag == "") continue
            if (MBUILT[s] && index("," SETBUILT[k] ",", "," tag ",") == 0)
                SETBUILT[k] = SETBUILT[k] (SETBUILT[k] ? "," : "") tag
            if (!pbuilt[tag]) continue
            if (!TSEEN[tag]) { TSEEN[tag] = 1; TORD[++ntag] = tag }
            if (MBUILT[s]) TBUILT[tag] = 1
            TSVC[tag] = TSVC[tag] (TSVC[tag] ? ", " : "") \
                sprintf("%s (%s)", s, (MBUILT[s] ? "build at " MBSRC[s] : "image at " MTSRC[s]))
        }
        for (i = 1; i <= ntag; i++) {
            tag = TORD[i]
            nrun++
            # decision: why-the-guard-reads-no-arrays
            if (SETORIGIN[k] == "default" && SETSUB[k] ~ /^"\$\{[A-Za-z_][A-Za-z0-9_]*\[[@*]\]\}"$/)
                runs[nrun] = sprintf("FAIL %s: an array word among the compose options at %s is not read (decision why-the-guard-reads-no-arrays), so no -f after it was read and the run %s image tag %s, which production is recreated from\n", \
                    root, SETSRC[k], ((SETBUILDS[k] == 1 && TBUILT[tag]) ? "builds" : "runs"), tag)
            else
                runs[nrun] = sprintf("FAIL %s: the gate run at %s %s image tag %s, which production is recreated from\n", \
                    root, SETSRC[k], ((SETBUILDS[k] == 1 && TBUILT[tag]) ? "builds" : "runs"), tag)
            runs[nrun] = runs[nrun] sprintf("  gate run:   %s over %s (%s)\n", \
                (SETSUB[k] == "-" ? "docker compose" : "docker compose " SETSUB[k]), pretty(k), SETORIGIN[k])
            runs[nrun] = runs[nrun] sprintf("  services:   %s\n", TSVC[tag])
            runs[nrun] = runs[nrun] p[tag]
        }
    }
    $1 == "svc" {
        if (!seensvc[$3, $5]) {
            seensvc[$3, $5] = 1
            if (FSVCS[$3] == "") FORDER[++nfiles] = $3
            FSVCS[$3] = FSVCS[$3] (FSVCS[$3] ? " " : "") $5
        }
        if ($2 != "gate" && $7 == "1") PRODBUILDS[$5] = $3 ":" $4
        SVCLINE[$3, $5] = $4; SVCTAG[$3, $5] = $6; SVCBUILT[$3, $5] = $7; SVCFLAG[$3, $5] = $8
        SVCSIDE[$3] = $2
        next
    }
    $1 == "fname" { PROJOF[$2] = $4; next }
    # Several calls can pass the same set. The one named in a finding is the one
    # that can build it (build, up, run, create), and a judged call before an
    # unjudged one — otherwise the report points at a call that rebuilds nothing.
    $1 == "set" {
        k = $7
        r = $4 * 2 + $8
        if (!(k in setseen)) { setseen[k] = 1; SETKEY[++nsets] = k; SETRANK[k] = -1 }
        if (r > SETRANK[k]) {
            SETRANK[k] = r; SETJUDGE[k] = $4; SETSRC[k] = $2 ":" $3
            SETORIGIN[k] = $5; SETSUB[k] = $6; SETBUILDS[k] = $8; SETUNREAD[k] = $9
        }
        nf = split(k, FL, ",")
        for (i = 1; i <= nf; i++) if (FL[i] != "") INSET[FL[i]] = 1
        next
    }
    $1 == "nopull" {
        nnopull++
        how = ($4 == "chose" ? "builds with a --pull that chose not to pull" \
            : ($4 == "upbuild" ? "builds through --build, whose --pull never pulls the base (build --pull first, then drop --build)" \
            : ($4 == "unread" ? "builds, and this check could not tell whether it pulls (a word there is a variable)" \
                : "builds without --pull")))
        pullnotes = pullnotes sprintf("%s %s: %s:%d %s, so a cached base can ship holes upstream fixed (T9/S8, card 1400; refused from %s)\n", \
            (pullrefused ? "FAIL" : "NOTE:"), root, $2, $3, how, refuse)
        next
    }
    $1 == "mention" {
        nment++
        mlist = mlist (mlist ? "; " : "") sprintf("%s:%d", $2, $3)
        next
    }
    $1 == "lanecopy" {
        lclist = lclist (lclist ? "; " : "") sprintf("%s:%d (%s copies %s, which a sourced file fills)", $2, $3, $4, $5)
        next
    }
    $1 == "setbad" {
        nsetbad++
        sblist = sblist (sblist ? "; " : "") sprintf("%s in %s:%d", $4, $2, $3)
        next
    }
    $1 == "arrword" {
        narr++
        arrfail = arrfail sprintf("FAIL %s: an array word among the compose options at %s:%d is not read (decision why-the-guard-reads-no-arrays), so the files it may name are not judged\n", root, $2, $3)
        next
    }
    $1 == "unres" {
        nunres++
        ulist = ulist (ulist ? "; " : "") sprintf("%s in %s:%d", $5, $3, $4)
        next
    }
    $1 == "img" {
        nres++
        tags[$5] = 1
        if ($6 == "1") built[$5] = 1
        if ($6 == "1" && $2 != "gate") pbuilt[$5] = 1
        if ($7 == "1") ninherited++
        if ($6 == "1" && index(odd, "|" $3 "|") && !oddseen[$3]) {
            oddseen[$3] = 1
            noddfiles++
            oddlist = oddlist (oddlist ? ", " : "") $3
        }
        if ($2 == "gate") { g[$5] = g[$5] sprintf("  gate:       %s:%s\n", $3, $4); gn[$5]++ }
        else              { p[$5] = p[$5] sprintf("  production: %s:%s\n", $3, $4); pn[$5]++ }
        next
    }
    END {
        for (i = 1; i <= nsets; i++) if (SETJUDGE[SETKEY[i]]) evalset(SETKEY[i])
        printf "  images:           %d resolved, %d unresolved", nres, nunres
        if (nunres) printf " — %s", ulist
        printf "\n"
        nbuilt = 0
        for (t in tags) if (built[t]) nbuilt++
        printf "  built tags:       %d", nbuilt
        if (ninherited) printf " (%d value(s) inherit a build through <<: or extends)", ninherited
        printf "\n"
        runsline = ""
        for (i = 1; i <= nsets; i++) {
            k = SETKEY[i]
            runsline = runsline (runsline ? "; " : "") sprintf("%s (%s, %s) %s", pretty(k), SETSRC[k], SETORIGIN[k], \
                (SETJUDGE[k] ? (SETBUILT[k] ? ((SETBUILDS[k] == 1 ? "builds " : "runs ") SETBUILT[k]) : "builds nothing") \
                 : (SETUNREAD[k] == 1 ? "not judged — a file it names was not read" \
                    : (SETSUB[k] == "-" ? "not judged — no subcommand read" : SETSUB[k] " builds nothing"))))
        }
        printf "  gate runs:        %s\n", (runsline ? runsline : "none read beside this root")
        if (nsetbad) printf "  unread -f values: %s\n", sblist
        if (lclist) printf "  lane command not judged: %s\n", lclist
        # A line naming docker compose that yielded no call — an eval, a wrapper
        # this reader cannot follow, or plain help text. Printed, never counted.
        if (nment)
            printf "  unjudged calls:   %s — a line naming docker compose that this reader could not read as a call\n", \
                mlist
        # An overlay tagging a service it does not build takes that build from the
        # file beside it. Naming production`s own tag there is already a shared
        # tag below; naming another is only as safe as the pairing, so say so.
        for (i = 1; i <= nfiles; i++) {
            f = FORDER[i]
            if (SVCSIDE[f] != "gate" || INSET[f]) continue
            ns = split(FSVCS[f], SN, " ")
            for (j = 1; j <= ns; j++) {
                s = SN[j]
                if (SVCTAG[f, s] == "" || SVCBUILT[f, s] == "1" || PRODBUILDS[s] == "") continue
                loose = loose (loose ? "; " : "") sprintf("%s:%s tags %s %s, over the build at %s", \
                    f, SVCLINE[f, s], s, SVCTAG[f, s], PRODBUILDS[s])
            }
        }
        if (loose) printf "  overlay tags:     %s — in no gate run read here\n", loose
        printf "  builds without pull: %d\n", nnopull
        printf "%s", pullnotes
        n = 0
        for (t in tags) if (built[t] && gn[t] && pn[t]) bad[++n] = t
        if (n == 0 && noddfiles == 0 && nrun == 0 && nsetbad == 0 && narr == 0 && !(pullrefused && nnopull)) {
            if (nbuilt == 0) {
                printf "ok %s: no built image tag resolved here — nothing a gate run could overwrite\n", root
                exit 0
            }
            printf "ok %s: %d built image tag(s), none shared between the gate and production", root, nbuilt
            if (nunres) printf " — %d value(s) unresolved and not judged", nunres
            printf "\n"
            exit 0
        }
        for (i = 2; i <= n; i++) {
            v = bad[i]; j = i - 1
            while (j >= 1 && bad[j] > v) { bad[j + 1] = bad[j]; j-- }
            bad[j + 1] = v
        }
        for (i = 1; i <= n; i++) {
            t = bad[i]
            printf "FAIL %s: image tag %s is built for the gate and run in production\n", root, t
            printf "%s%s", g[t], p[t]
        }
        for (i = 1; i <= nrun; i++) printf "%s", runs[i]
        printf "%s", arrfail
        if (nsetbad)
            printf "FAIL %s: %d compose call(s) here name files this check could not read, so what they build is not judged\n", \
                root, nsetbad
        if (noddfiles) {
            printf "FAIL %s: %s builds an image tag and is named neither for the gate nor for production", root, oddlist
            printf " — rename it *ci* or *e2e* if a gate run builds it, *prod* if production runs it\n"
        }
        if (n) printf "gate-image-tags: %d shared tag(s) — a gate run can overwrite what production is recreated from (T9)\n", n
        if (nrun) printf "gate-image-tags: %d gate run(s) reach a tag production is recreated from (T9)\n", nrun
        if (noddfiles) printf "gate-image-tags: %d unrecognised compose file(s) build a tag — which side builds it is a guess (T9)\n", noddfiles
        if (nsetbad) printf "gate-image-tags: %d unread compose call(s) — a set this check cannot read is a set it cannot clear (T9)\n", nsetbad
        if (pullrefused && nnopull) printf "gate-image-tags: %d gate build(s) do not pull their base (T9/S8, card 1400)\n", nnopull
        if (narr) printf "gate-image-tags: %d unread array word(s) among compose options — a set this check cannot read is a set it cannot clear (T9)\n", narr
        exit 1
    }