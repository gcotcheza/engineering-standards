
        function ind(s) { match(s, /^ */); return RLENGTH }
        function skippable(s) { return (s ~ /^ *$/ || s ~ /^ *#/) }
        function unquote(v) {
            q = sprintf("%c", 39)
            if (substr(v, 1, 1) == q || substr(v, 1, 1) == "\"") v = substr(v, 2)
            if (substr(v, length(v), 1) == q || substr(v, length(v), 1) == "\"") v = substr(v, 1, length(v) - 1)
            return v
        }
        function brace(s) { gsub(/\$\{[^}]*\}/, "", s); return index(s, "{") }
        # No tag carries flow-map punctuation: a value holding it was read in part.
        function flowish(v,   s) { s = v; gsub(/\$\{[^}]*\}/, "", s); return (s ~ /[][{},]/) }
        # The key of a mapping line, dequoted: "image" and image come back alike.
        function keyword(s,   k) {
            k = s
            sub(/^ */, "", k)
            if (k !~ /:/) return ""
            sub(/ *:.*$/, "", k)
            return unquote(k)
        }
        function resolve(v,   d) {
            while (match(v, /\$\{[A-Za-z_][A-Za-z0-9_]*:-[^}]*\}/)) {
                d = substr(v, RSTART, RLENGTH)
                sub(/^\$\{[A-Za-z_][A-Za-z0-9_]*:-/, "", d)
                sub(/\}$/, "", d)
                v = substr(v, 1, RSTART - 1) d substr(v, RSTART + RLENGTH)
            }
            return v
        }
        # Compose lower-cases a project name and drops what is not [a-z0-9_-].
        function normproj(s,   out, i, c) {
            s = tolower(s)
            out = ""
            for (i = 1; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c ~ /[a-z0-9_-]/) out = out c
            }
            sub(/^[_-]+/, "", out)
            return out
        }
        # A registry may carry a port and a digest has no tag, so only a last
        # path segment without a colon is missing one.
        function normtag(v,   last) {
            if (v ~ /@/) return v
            last = v
            sub(/^.*\//, "", last)
            if (last !~ /:/) v = v ":latest"
            return v
        }
        # An `image:` line as a tag, or "?" where the value cannot be read.
        function imgvalue(s,   v, raw) {
            v = s
            sub(/^ *image *: */, "", v)
            sub(/ +#.*$/, "", v)
            sub(/ +$/, "", v)
            v = unquote(v)
            raw = v
            v = resolve(v)
            if (v == "" || v ~ /\$/ || flowish(raw)) return "?"
            return normtag(v)
        }
        { sub(/\r$/, ""); L[NR] = $0 }
        END {
            q = sprintf("%c", 39)
            for (i = 1; i <= NR; i++) {
                if (L[i] !~ /^ *[^ #]+ *: *&[A-Za-z0-9_.-]+/) continue
                name = L[i]
                sub(/^[^&]*&/, "", name)
                sub(/[^A-Za-z0-9_.-].*$/, "", name)
                anchor[name] = 1
                I = ind(L[i])
                for (j = i + 1; j <= NR; j++) {
                    if (skippable(L[j])) continue
                    if (ind(L[j]) <= I) break
                    if (L[j] ~ /^ *build *:/) anchorbuild[name] = 1
                    if (L[j] ~ /^ *image *:/) { anchorimage[name] = 1; anchorimgv[name] = imgvalue(L[j]) }
                }
            }
            np = 0
            for (i = 1; i <= NR; i++) {
                if (L[i] !~ /^name *:/ || ind(L[i]) != 0) continue
                v = L[i]
                sub(/^name *: */, "", v)
                sub(/ +#.*$/, "", v)
                sub(/ +$/, "", v)
                v = normproj(resolve(unquote(v)))
                if (v != "") { np = 1; PROJ[1] = v }
                break
            }
            # One invocation carries one project name, so a file with no `name:`
            # of its own can be built under any name declared beside it.
            if (np == 0) {
                nc = split(cands, CA, "\t")
                for (i = 1; i <= nc; i++) {
                    v = normproj(resolve(unquote(CA[i])))
                    if (v == "" || projseen[v]++) continue
                    PROJ[++np] = v
                }
                if (np == 0) { np = 1; PROJ[1] = normproj(dir) }
            }
            for (i = 1; i <= NR; i++) {
                if (L[i] !~ /^ *image *:/) continue
                v = L[i]
                sub(/^ *image *: */, "", v)
                sub(/ +#.*$/, "", v)
                sub(/ +$/, "", v)
                v = unquote(v)
                raw = v
                v = resolve(v)
                if (v == "" || v ~ /\$/ || flowish(raw)) {
                    printf "unres\t%s\t%s\t%d\t%s\t0\t0\n", side, file, i, raw
                    continue
                }
                I = ind(L[i])
                st = 1
                for (j = i - 1; j >= 1; j--) {
                    if (skippable(L[j])) continue
                    if (ind(L[j]) < I) { st = j + 1; break }
                }
                en = NR
                for (j = i + 1; j <= NR; j++) {
                    if (skippable(L[j])) continue
                    if (ind(L[j]) < I) { en = j - 1; break }
                }
                built = 0
                inherited = 0
                for (j = st; j <= en; j++) {
                    if (ind(L[j]) != I) continue
                    if (L[j] ~ /^ *build *:/) { built = 1; continue }
                    if (L[j] ~ /^ *extends *:/) { built = 1; inherited = 1; continue }
                    if (L[j] !~ /^ *<< *: *\*/) continue
                    a = L[j]
                    sub(/^[^*]*\*/, "", a)
                    sub(/[^A-Za-z0-9_.-].*$/, "", a)
                    if (anchorbuild[a] || !anchor[a]) { built = 1; inherited = 1 }
                }
                printf "img\t%s\t%s\t%d\t%s\t%d\t%d\n", side, file, i, normtag(v), built, inherited
            }
            # build.tags names tags the build writes, beside or instead of image:.
            for (i = 1; i <= NR; i++) {
                if (L[i] !~ /^ *build *:/) continue
                BI = ind(L[i])
                for (j = i + 1; j <= NR; j++) {
                    if (skippable(L[j])) continue
                    if (ind(L[j]) <= BI) break
                    if (L[j] !~ /^ *tags *:/) continue
                    TI = ind(L[j])
                    v = L[j]
                    sub(/^ *tags *: */, "", v)
                    sub(/ +#.*$/, "", v)
                    sub(/ +$/, "", v)
                    if (v != "") {
                        printf "unres\t%s\t%s\t%d\ta build tags: list written in a form this check cannot read\t0\t0\n",
                            side, file, j
                        break
                    }
                    for (k = j + 1; k <= NR; k++) {
                        if (skippable(L[k])) continue
                        if (L[k] !~ /^ *- */) { if (ind(L[k]) <= TI) break; continue }
                        if (ind(L[k]) < TI) break
                        v = L[k]
                        sub(/^ *- */, "", v)
                        sub(/ +#.*$/, "", v)
                        sub(/ +$/, "", v)
                        v = unquote(v)
                        raw = v
                        v = resolve(v)
                        if (v == "" || v ~ /\$/ || flowish(raw)) {
                            printf "unres\t%s\t%s\t%d\t%s\t0\t0\n", side, file, k, raw
                            continue
                        }
                        printf "img\t%s\t%s\t%d\t%s\t1\t0\n", side, file, k, normtag(v)
                    }
                    break
                }
            }
            svcs = 0
            for (i = 1; i <= NR; i++) {
                if (ind(L[i]) == 0 && keyword(L[i]) == "services") { svcs = i; break }
            }
            if (svcs) {
                v = L[svcs]
                sub(/^[^:]*: */, "", v)
                sub(/ +#.*$/, "", v)
                if (v !~ /^ *$/)
                    printf "unres\t%s\t%s\t%d\tthe services of this file (written in a form this check cannot read)\t0\t0\n",
                        side, file, svcs
            }
            # A file whose services: this check never found still builds things.
            bre = "(^|[^A-Za-z0-9_.-])[\"" q "]?(image|build)[\"" q "]? *:"
            for (i = 1; !svcs && i <= NR; i++) {
                if (L[i] !~ bre) continue
                printf "unres\t%s\t%s\t%d\tthe services of this file (no top-level services: line this check can read)\t0\t0\n",
                    side, file, i
                break
            }
            SI = -1
            for (i = svcs + 1; svcs && i <= NR; i++) {
                if (skippable(L[i])) continue
                if (ind(L[i]) == 0) break
                if (SI < 0) SI = ind(L[i])
                if (ind(L[i]) != SI || L[i] !~ /^ *[^ #]+ *:/) continue
                svc = L[i]
                sub(/^ */, "", svc)
                sub(/ *:.*$/, "", svc)
                svc = unquote(svc)
                hasimage = 0; hasbuild = 0; inherited = 0; extended = 0; unknown = ""
                own = ""; viaanchor = ""
                murk = (L[i] !~ /^ *[A-Za-z0-9_.-]+ *:/ || brace(L[i]))
                DI = -1
                for (j = i + 1; j <= NR; j++) {
                    if (skippable(L[j])) continue
                    if (ind(L[j]) <= SI) break
                    if (DI < 0) DI = ind(L[j])
                    if (ind(L[j]) != DI) continue
                    kw = keyword(L[j])
                    if ((kw == "image" || kw == "build" || kw == "extends") &&
                        (brace(L[j]) || L[j] !~ /^ *(image|build|extends) *:/)) murk = 1
                    if (L[j] ~ /^ *image *:/) { hasimage = 1; own = imgvalue(L[j]); continue }
                    if (L[j] ~ /^ *build *:/) { hasbuild = 1; continue }
                    if (L[j] ~ /^ *extends *:/) { hasbuild = 1; inherited = 1; extended = 1; continue }
                    if (L[j] !~ /^ *<< *: *\*/) continue
                    a = L[j]
                    sub(/^[^*]*\*/, "", a)
                    sub(/[^A-Za-z0-9_.-].*$/, "", a)
                    if (anchorimage[a]) { hasimage = 1; viaanchor = anchorimgv[a] }
                    if (anchorbuild[a] || !anchor[a]) { hasbuild = 1; inherited = 1 }
                    if (!anchor[a]) unknown = a
                }
                # One record per service for the merged-set reader: what this file
                # alone says, before any overlay is laid over it.
                tg = (own != "" ? own : viaanchor)
                flag = "ok"
                if (murk) flag = "murk"
                else if (unknown != "" || (extended && tg == "")) flag = "unres"
                if (tg == "?") { tg = ""; flag = "unres" }
                printf "svc\t%s\t%s\t%d\t%s\t%s\t%d\t%s\n", side, file, i, svc, tg, hasbuild, flag
                # Fail closed: a body these line-regexes cannot read is not a pass.
                if (murk) {
                    printf "unres\t%s\t%s\t%d\tthe body of %s (written in a form this check cannot read)\t0\t0\n",
                        side, file, i, svc
                    continue
                }
                if (hasimage || !hasbuild) continue
                if (unknown != "") {
                    printf "unres\t%s\t%s\t%d\tthe image of %s (merges *%s, not defined here)\t0\t0\n",
                        side, file, i, svc, unknown
                    continue
                }
                if (extended) {
                    printf "unres\t%s\t%s\t%d\tthe image of %s (extends a service, whose image: is not read here)\t0\t0\n",
                        side, file, i, svc
                    continue
                }
                for (k = 1; k <= np; k++)
                    printf "img\t%s\t%s\t%d\t%s\t1\t%d\n", side, file, i, normtag(PROJ[k] "-" svc), inherited
            }
        }