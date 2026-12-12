
        function pad(c, n,   s, i) { s = ""; for (i = 0; i < n; i++) s = s c; return s }
        # Whether a word at j stands where a command starts: after ; & | ( { or then/do/else/elif.
        function cmdpos(s, j,   p, w) {
            p = substr(s, 1, j - 1); sub(/[ \t]+$/, "", p)
            if (p == "" || p ~ /[;&|({]$/) return 1
            w = p; sub(/.*[^A-Za-z]/, "", w)
            return (w ~ /^(then|do|else|elif)$/ && (w == p || substr(p, length(p) - length(w), 1) ~ /[ \t;&|(]/))
        }
        # C code, S single-quoted, D double-quoted, N comment, H heredoc body.
        # A $( inside double quotes is code again until its own ), then quoted; a ( in
        # ${ } or a case pattern ) does not count, and one left open is LEXOPEN.
        function lex(   i, line, n, m, j, c, st, hd, nhd, tok, hre, ns, PD, BR, CS, CL, OPL, w, a) {
            st = 0; hd = ""; ns = 0; LEXOPEN = 0
            hre = "^<<[-~]?[ \t]*[\\\\\"" q "]?[A-Za-z_][A-Za-z0-9_]*[\"" q "]?"
            for (i = 1; i <= NR; i++) {
                line = L[i]; n = length(line); m = ""
                if (hd != "") {
                    tok = line; sub(/^[ \t]*/, "", tok); sub(/[ \t]*$/, "", tok)
                    if (tok == hd) hd = ""
                    M[i] = pad("H", n)
                    continue
                }
                j = 1; nhd = ""
                while (j <= n) {
                    c = substr(line, j, 1)
                    if (st == 1) { m = m "S"; if (c == q) st = 0; j++; continue }
                    if (st == 2) {
                        if (c == "\\" && j < n) { m = m "DD"; j += 2; continue }
                        if (c == "$" && substr(line, j + 1, 1) == "(") {
                            ns++; PD[ns] = 0; BR[ns] = 0; CS[ns] = 0; OPL[ns] = i
                            st = 0; m = m "CC"; j += 2; continue
                        }
                        m = m "D"; if (c == "\"") st = 0; j++; continue
                    }
                    pe = PATEND
                    if (c !~ /[ \t]/) PATEND = 0
                    if (c == "\\") { if (j < n) { m = m "CC"; j += 2 } else { m = m "C"; j++ } continue }
                    if (c == q) { st = 1; m = m "S"; j++; continue }
                    if (c == "\"") { st = 2; m = m "D"; j++; continue }
                    if (c == "#" && (j == 1 || substr(line, j - 1, 1) ~ /[ \t;&|(]/)) {
                        m = m pad("N", n - j + 1); j = n + 1; continue
                    }
                    if (substr(line, j, 3) == "<<<") { m = m "CCC"; j += 3; continue }
                    if (substr(line, j, 2) == "<<" && match(substr(line, j), hre)) {
                        tok = substr(line, j + RSTART - 1, RLENGTH)
                        sub(/^<<[-~]?[ \t]*/, "", tok)
                        gsub("[\"" q "\\\\]", "", tok)
                        nhd = tok
                        m = m pad("C", RLENGTH); j += RLENGTH; continue
                    }
                    if (ns && c == "$" && substr(line, j + 1, 1) == "{") { BR[ns]++; m = m "CC"; j += 2; continue }
                    if (ns && BR[ns]) { if (c == "}") BR[ns]--; m = m "C"; j++; continue }
                    if (ns && (cmdpos(line, j) || pe)) {
                        w = substr(line, j, 4); a = substr(line, j + 4, 1)
                        if (w == "case" && (a == "" || a ~ /[ \t]/)) { CS[ns]++; CL[ns "," CS[ns]] = PD[ns] }
                        else if (w == "esac" && CS[ns] && (a == "" || a ~ /[ \t;&|)]/)) CS[ns]--
                    }
                    if (ns && c == "(") PD[ns]++
                    else if (ns && c == ")") {
                        # A command starts straight after a case pattern's ).
                        if (CS[ns] && CL[ns "," CS[ns]] == PD[ns]) PATEND = 1
                        else if (PD[ns]) PD[ns]--
                        else { ns--; st = 2 }
                    }
                    m = m "C"; j++
                }
                M[i] = m
                if (nhd != "") hd = nhd
            }
            if (ns) LEXOPEN = OPL[1]
        }
        # A command can run past its line: a trailing \, &&, || or | or an unclosed ( continues it.
        function needjoin(s, mk,   j, c, mc, depth, br, lj) {
            depth = 0; br = 0; lj = 0
            for (j = 1; j <= length(s); j++) {
                mc = substr(mk, j, 1); c = substr(s, j, 1)
                if (mc != "N" && c !~ /[ \t]/) lj = (mc == "C") ? j : 0
                if (mc != "C") continue
                if (c == "$" && substr(s, j + 1, 1) == "{" && substr(mk, j + 1, 1) == "C") { br++; j++; continue }
                if (br) { if (c == "}") br--; continue }
                if (c == "(") depth++
                else if (c == ")" && depth > 0) depth--
            }
            if (depth > 0) return 1
            if (lj && substr(s, lj - 1, 2) ~ /^(&&|\|&)$/ && substr(s, lj - 2, 1) != "\\") return 1
            if (lj && substr(s, lj, 1) == "|" && substr(s, lj - 1, 1) != "\\") return 1
            return (substr(s, length(s), 1) == "\\" && substr(mk, length(mk), 1) == "C")
        }
        # TMK[k] is the mark of token k's first character, TPOS[k] where it starts in s.
        function tokenize(s, mk,   j, n, c, mc, tok, cnt) {
            split("", T); split("", TMK); split("", TPOS)
            cnt = 0; tok = ""; n = length(s)
            for (j = 1; j <= n; j++) {
                c = substr(s, j, 1); mc = substr(mk, j, 1)
                if (mc == "N" || mc == "H") break
                if (mc == "C" && c ~ /[ \t]/) { if (tok != "") { T[++cnt] = tok; tok = "" } continue }
                if (mc == "C" && c ~ /[;()&|{}<>]/) {
                    if (tok != "") { T[++cnt] = tok; tok = "" }
                    T[++cnt] = c; TMK[cnt] = mc; TPOS[cnt] = j; continue
                }
                if (tok == "") { TMK[cnt + 1] = mc; TPOS[cnt + 1] = j }
                tok = tok c
            }
            if (tok != "") T[++cnt] = tok
            return cnt
        }
        # decision: t9-conditional-export-may-be-unset
        # A keyword opens or closes a block only unquoted and where a command starts;
        # a line a trailing \ continues keeps the position the line before it ended in.
        function blocks(   i, k, cnt, t, sd, cp, was, prev, bsj, f, STK, FNS, pf, y) {
            sd = 0; prev = 0; bsj = 0; pf = ""
            for (i = 1; i <= NR; i++) {
                cnt = tokenize(L[i], M[i])
                LDEP[i] = sd
                for (y = sd; y >= 1 && INFN[i] == ""; y--) if (STK[y] == "{") INFN[i] = FNS[y]
                if (!cnt) { bsj = 0; continue }
                f = match(L[i], /[^ \t]/)
                TOPL[i] = (!sd && !prev && substr(M[i], f, 1) == "C" && !needjoin(L[i], M[i]))
                PLAINCF[i] = TOPL[i] && ((cnt == 1 && T[1] ~ /^COMPOSE_FILE=/) ||
                    (cnt == 2 && T[1] == "export" && T[2] ~ /^COMPOSE_FILE(=|$)/))
                if (!bsj) cp = 1
                bsj = (substr(L[i], length(L[i]), 1) == "\\" && substr(M[i], length(M[i]), 1) == "C")
                for (k = 1; k <= cnt; k++) {
                    t = T[k]
                    if (k == cnt && bsj && t == "\\") break
                    was = cp && TMK[k] == "C"; cp = 0
                    if (t == "(") { STK[++sd] = "("; cp = 1 }
                    else if (t == ")") { if (sd && STK[sd] == "(") { sd--; cp = (T[k - 1] == "(") } else cp = (sd && STK[sd] == "case") }
                    else if (t ~ /^[;&|]$/) cp = 1
                    else if (t == "{" && (was || T[k - 2] ~ /^(function|coproc)$/)) {
                        STK[++sd] = "{"; cp = 1
                        FNS[sd] = (k == 1) ? pf : (T[k - 1] == ")" && T[k - 2] == "(") ? T[k - 3] : (T[k - 2] == "function") ? T[k - 1] : ""
                    }
                    else if (was && t ~ /^(if|while|until)$/) { STK[++sd] = (t == "if") ? "if" : "loop"; cp = 1 }
                    else if (was && t ~ /^(for|select)$/) STK[++sd] = "loop"
                    else if (was && t == "case") STK[++sd] = "case"
                    else if (was && t ~ /^(fi|esac|done|\})$/) { if (sd && STK[sd] == SHUT[t]) sd-- }
                    else if (was && t ~ /^(then|do|else|elif|!|time|coproc)$/) cp = 1
                    if (sd > LDEP[i]) LDEP[i] = sd
                    TD[i, k] = sd
                }
                prev = needjoin(L[i], M[i])
                pf = (cnt >= 3 && T[cnt] == ")" && T[cnt - 1] == "(") ? T[cnt - 2] : ""
            }
        }
        # Every assignment in file order, so a call reads what was set above it
        # rather than whatever the file happened to set last.
        function note(nm, val, ex, cond, ln, k) {
            nasg++; AN[nasg] = nm; AV[nasg] = val; AE[nasg] = ex; AC[nasg] = cond; AL[nasg] = ln; AK[nasg] = k
        }
        # decision: t9-conditional-export-may-be-unset
        # eval and env -S are not parsed, whatever their text spells: either notes a conditional
        # clear at word 0. An unquoted $'…' or $"…" outside ${ } counts too as a command word, or
        # as the first word after command, builtin, env or time.
        function evalorsplit(cnt, i,   k, t, dq, cw, wrap, env, pe, p) {
            cw = 1; wrap = 0; env = 0
            for (k = 1; k <= cnt; k++) {
                if (T[k] == "{" && T[k - 1] ~ /\$$/) {
                    for (pe = 1; pe && k < cnt; ) {
                        k++; t = T[k]; gsub("[\"" q "\\\\]", "", t)
                        if (t == "eval") return 1
                        if (T[k] == "}") pe--; else if (T[k] == "{" && T[k - 1] ~ /\$$/) pe++
                    }
                    continue
                }
                if (T[k] ~ /^[;&|(){}]$/) { cw = 1; wrap = 0; env = 0; continue }
                if (T[k] ~ /^[0-9]+$/ && T[k + 1] ~ /^[<>]$/) continue
                if (T[k] ~ /^[<>]$/) { while (T[k + 1] ~ /^[<>&|]$/) k++; k++; continue }
                if ((cw || env) && T[k] ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=/) continue
                dq = 0
                for (p = 1; p < length(T[k]); p++)
                    if (substr(T[k], p, 2) ~ ("^\\$[\"" q "]") && substr(LM[i], TPOS[k] + p - 1, 1) == "C") dq = 1
                if (dq && (cw || wrap)) return 1
                t = T[k]; gsub("[\"" q "\\\\]", "", t)
                if (t == "eval") return 1
                if (env && t ~ /^-[A-Za-z0-9]*S/) return 1
                if (!cw) { if (wrap && t !~ /^-/) { wrap = (t ~ /^(command|builtin|time)$/ || t ~ /(^|\/)env$/); env = (t ~ /(^|\/)env$/) } continue }
                if (t ~ /^(if|while|until|then|do|else|elif|!)$/) continue
                wrap = (t ~ /^(command|builtin|time)$/ || t ~ /(^|\/)env$/)
                env = (t ~ /(^|\/)env$/); cw = 0
            }
            return 0
        }
        # A command in a pipeline or ended by a lone & runs in a subshell; >& and &> are redirects.
        function subshell(k, cnt,   y) {
            for (y = k - 1; y >= 1 && T[y] !~ /^([;(){}]|then|do|else|elif)$/; y--) {
                if (T[y] == "|") return (T[y - 1] != "|")
                if (T[y] == "&" && T[y - 1] == "|") return 1
                if (T[y] == "&" && T[y - 1] !~ /^[<>]$/) break
            }
            for (y = k + 1; y <= cnt && T[y] !~ /^[;(){}]$/; y++) {
                if (T[y] == "|") return (T[y + 1] != "|")
                if (T[y] == "&" && T[y + 1] == "&") return 0
                if (T[y] == "&" && T[y - 1] !~ /^[<>]$/ && T[y + 1] != ">") return 1
            }
            return 0
        }
        # Above the call: an earlier line, or this line before the call's word (CURK).
        function above(z, ln) { return (AL[z] < ln || (AL[z] == ln && AK[z] < CURK)) }
        # The call's own prefix words (CALLPFX up to CURK) are its environment, not the shell's.
        function own(z) { return (AL[z] == CURLN && AK[z] >= CALLPFX && AK[z] < CURK) }
        # The value a call reads: the assignments above it, in order. An
        # unconditional one replaces what is possible, one inside a branch adds
        # to it, and two possible values are not a value (VARSPLIT).
        function varval(nm, ln,   z, poss, np, S) {
            S = sprintf("%c", 1)
            poss = ""; np = 0; VARHAVE = 0; VARSPLIT = 0; VARIDX = 0; VARUNREAD = ""
            for (z = 1; z <= nasg; z++) {
                if (AN[z] != nm || own(z)) continue
                # A call inside a block or function runs after the lines below it too.
                if (!above(z, ln)) { if (nm == "COMPOSE_FILE" && LDEP[ln] && VARUNREAD == "") VARUNREAD = CFBELOW; continue }
                if (nm == "COMPOSE_FILE" && AC[z]) VARUNREAD = CFUNREAD
                if (AE[z] == 2) continue
                VARHAVE = 1; VARIDX = z
                if (!AC[z]) { poss = AV[z]; np = 1; continue }
                # Nothing set above a branch: unset stays possible beside it.
                if (!np) np = 1
                if (index(S poss S, S AV[z] S) == 0) { poss = poss (np ? S : "") AV[z]; np++ }
            }
            VARSPLIT = (np > 1)
            return (VARSPLIT ? "" : poss)
        }
        function varexp(nm, ln,   z, e) {
            e = 0
            for (z = 1; z <= nasg; z++) {
                if (!above(z, ln) || AN[z] != nm || own(z)) continue
                if (AE[z] > 0) e = 1
                else if (AE[z] < 0 && !AC[z]) e = 0
            }
            return e
        }
        function expand(v,   r, nm, val) {
            for (r = 0; r < 4; r++) {
                if (!match(v, /\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/)) break
                nm = substr(v, RSTART, RLENGTH)
                gsub(/[${}]/, "", nm)
                val = varval(nm, CURLN)
                if (VARUNREAD != "") { UNREADWHY = VARUNREAD; return "" }
                if (VARSPLIT) { SPLITVAR = nm; return "" }
                if (!VARHAVE) break
                v = substr(v, 1, RSTART - 1) val substr(v, RSTART + RLENGTH)
            }
            EXPUNSET = match(v, /\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/) ? 1 : 0
            return v
        }
        function bad(t) { BAD = BAD (BAD ? "; " : "") t }
        # The words from p to the end of a build: does it pull its base? Only a bare --pull or
        # --pull=true does; the last one wins.
        function pullnote(p, cnt,   t, v, why, pulls) {
            why = "none"; pulls = 0
            for (; p <= cnt && T[p] !~ /^[;()}|&<>]$/; p++) {
                t = T[p]; gsub("[\"" q "]", "", t)
                if (t == "--pull" || t ~ /^--pull=/) {
                    v = (t == "--pull") ? "true" : substr(t, 8)
                    gsub("[\"" q "]", "", v)
                    pulls = (v == "true")
                    why = (v ~ /\$/) ? "unread" : "chose"
                } else if (t ~ /\$/ && why == "none") why = "unread"
            }
            if (!pulls) out(sprintf("nopull\t%s\t%d\t%s\n", script, CURLN, why), 0)
        }
        # Does an up|run|create name --build among its options? The first service word of a run ends them.
        function upbuilds(p, cnt, run,   t, skip) {
            for (; p <= cnt && T[p] !~ /^[;()}|&<>]$/; p++) {
                t = T[p]; gsub("[\"" q "]", "", t)
                if (skip) skip = 0
                else if (t == "--build") return 1
                else if (t ~ /^(--pull|--attach|--exit-code-from|--no-attach|--scale|-t|--timeout|--wait-timeout|--cap-add|--cap-drop|--entrypoint|-e|--env|--env-from-file|-l|--label|--name|-p|--publish|-u|--user|-v|--volume|-w|--workdir)$/) skip = 1
                else if (run && t !~ /^-/) return 0
            }
            return 0
        }
        # A record is held back until the end: a file set defined for a wrapper
        # is judged where the wrapper is used, so its own line says nothing.
        function out(t, d) { nout++; OUTT[nout] = t; OUTD[nout] = d }
        function arrayword(p,   a) {
            a = "[!#]?[A-Za-z_][A-Za-z0-9_]*\\[[@*]\\]"
            return (T[p] ~ ("\\$\\{" a) || (T[p] ~ /\$$/ && T[p + 1] == "{" && T[p + 2] ~ ("^" a)))
        }
        # A wrapper is read the way a variable is: the definitions above the use,
        # an unconditional one replacing what is possible and one inside a branch
        # adding to it. Two possible file sets are not a file set.
        function wrapval(nm, ln,   z, np, S, key, poss) {
            S = sprintf("%c", 1)
            poss = ""; np = 0
            WRAPHAVE = 0; WRAPSPLIT = 0; WFSET = ""; WBAD = ""; WNAMED = 0; WLINES = ""
            for (z = 1; z <= nwrap; z++) {
                if (WDL[z] >= ln || WDN[z] != nm) continue
                WRAPHAVE = 1
                WLINES = WLINES (WLINES ? "," : "") WDL[z]
                key = WDF[z] S WDB[z] S WDNM[z]
                if (!WDC[z]) { poss = key; np = 1 }
                else if (index(S poss S, S key S) == 0) { poss = poss (np ? S : "") key; np++ }
                WFSET = WDF[z]; WBAD = WDB[z]; WNAMED = WDNM[z]
            }
            WRAPSPLIT = (np > 1)
            return WRAPHAVE
        }
        # A compose file is named by its basename here, but a directory written
        # out must be this root: `-f infra/x.yml` is not the x.yml beside it.
        # A directory the script computes from its own path is this root; one
        # only the environment names is not a directory this check can resolve.
        function addfile(v,   b, d) {
            SPLITVAR = ""; UNREADWHY = ""
            b = expand(v)
            gsub("[\"" q "]", "", b)
            if (UNREADWHY != "") { bad(v " (" UNREADWHY ")"); return }
            if (SPLITVAR != "") {
                bad(v " (" SPLITVAR " takes more than one value above this line)"); return
            }
            if (index(b, "/")) {
                d = b; sub(/\/[^\/]*$/, "", d)
                if (d ~ /\$/) {
                    if (EXPUNSET) { bad(v " (under a directory only the environment names)"); return }
                } else if (d != "." && d != root) { bad(b " (not beside this root)"); return }
            }
            sub(/.*\//, "", b)
            if (b == "" || b ~ /\$/) { bad(v); return }
            if (index(known, "\t" b "\t") == 0) { bad(b); return }
            if (index("," FSET, "," b ",") == 0) FSET = FSET b ","
        }
        # `docker compose` as a command word, outside a comment. A line holding
        # one and yielding no call is printed, not read as no call at all.
        function mentions(s, mk,   p, seg) {
            seg = ""
            for (p = 1; p <= length(s); p++)
                seg = seg (substr(mk, p, 1) ~ /^[NH]$/ ? " " : substr(s, p, 1))
            return (seg ~ /docker[ \t]+compose([ \t]|$)/ || seg ~ /docker-compose([ \t;&|)]|$)/)
        }
        BEGIN {
            q = sprintf("%c", 39)
            SHUT["fi"] = "if"; SHUT["esac"] = "case"; SHUT["done"] = "loop"; SHUT["}"] = "{"
            CFUNREAD = "COMPOSE_FILE is assigned, exported or cleared other than on a plain top-level line above this call"
            CFBELOW = "COMPOSE_FILE is assigned, exported or cleared on a line below this call, which runs inside a block or function"
            while (prefile != "" && (getline pl < prefile) > 0)
                if (split(pl, PF, "\t") >= 5) note(PF[2], PF[3], PF[4], PF[5], PF[1])
            srcln = srcbad; sub(/:.*$/, "", srcln); srcln += 0
            srcpath = srcbad; sub(/^[0-9]*:/, "", srcpath)
        }
        { sub(/\r$/, ""); L[NR] = $0 }
        END {
            lex()
            blocks()
            for (i = 1; i <= NR; i++) {
                s = L[i]; mk = M[i]; j = i
                while (j < NR && needjoin(s, mk)) {
                    while (substr(mk, length(mk), 1) == "N") { s = substr(s, 1, length(s) - 1); mk = substr(mk, 1, length(mk) - 1) }
                    # The \ that joined the lines is not a token of the command.
                    if (substr(s, length(s), 1) == "\\" && substr(mk, length(mk), 1) == "C") {
                        s = substr(s, 1, length(s) - 1); mk = substr(mk, 1, length(mk) - 1)
                    }
                    j++; s = s " " L[j]; mk = mk "C" M[j]
                }
                if (substr(s, length(s), 1) == "\\" && substr(mk, length(mk), 1) == "C") {
                    s = substr(s, 1, length(s) - 1); mk = substr(mk, 1, length(mk) - 1)
                }
                LS[i] = s; LM[i] = mk; LE[i] = j
            }
            skipto = 0
            for (i = 1; i <= NR; i++) {
                # A line a join already read is read there, inside its ( ), not again.
                if (i <= skipto) continue
                skipto = LE[i]
                cnt = tokenize(LS[i], LM[i])
                if (evalorsplit(cnt, i)) note("COMPOSE_FILE", "", -1, 1, i, 0)
                head = 1; ex = 0; dx = 0; eo = 0; un = 0; lc = 0
                for (k = 1; k <= cnt; k++) {
                    t = T[k]
                    if (t == ";") lc = 0
                    else if ((t == "&" && T[k + 1] == "&") || (t == "|" && T[k + 1] == "|")) lc = 1
                    cond = (!TOPL[i] || TD[i, k] || lc || subshell(k, cnt)) ? 1 : 0
                    tq = t; gsub("[\"" q "]", "", tq)
                    if (!PLAINCF[i] && (tq ~ /^([A-Za-z_][A-Za-z0-9_]*=|-[A-Za-z]*u|--unset=)?COMPOSE_FILE(\[.*\])?((\+|:)?=.*)?$/ ||
                        tq ~ /\$\{COMPOSE_FILE:?=/)) note("COMPOSE_FILE", "", -1, 1, i, k)
                    if (head && t ~ /^(export|declare|typeset|local|readonly)$/) { ex = 1; dx = (t == "export"); eo = 0; head = 0; continue }
                    if (ex && !eo && t == "--") { eo = 1; continue }
                    if (ex && !eo && t ~ /^[-+][A-Za-z]+$/) {
                        if (t ~ /^-[A-Za-z]*x/) dx = 1
                        else if (t ~ /^-[A-Za-z]*n/ || t ~ /^\+[A-Za-z]*x/) dx = -1
                        continue
                    }
                    if (ex && dx < 0 && t ~ /^[A-Za-z_][A-Za-z0-9_]*$/) { note(t, "", -1, cond, i, k); continue }
                    if (head && t == "unset") { un = 1; head = 0; continue }
                    if (un && t !~ /^[;()&|{}<>]$/) {
                        if (t ~ /^-[A-Za-z]*f/) un = 0
                        else if (t ~ /^[A-Za-z_][A-Za-z0-9_]*$/) note(t, "", -1, cond, i, k)
                        continue
                    }
                    if ((head || ex) && t ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
                        nm = t; sub(/=.*$/, "", nm)
                        vv = t; sub(/^[^=]*=/, "", vv); gsub("[\"" q "]", "", vv)
                        e = ex ? dx : ((k < cnt && T[k + 1] !~ /^[;()&|{}<>]$/) ? 1 : 0)
                        for (z = k + 1; z <= cnt && T[z] ~ /^[A-Za-z_][A-Za-z0-9_]*=/; z++) ;
                        # Only a command after the assignments takes them as its environment.
                        if (!ex && (z > cnt || T[z] ~ /^[;()&|{}<>]$/)) e = 0
                        # Held only by one command: after it, unset is as possible.
                        note(nm, vv, e, (cond || (!ex && z <= cnt && T[z] !~ /^[;()&|{}<>]$/)) ? 1 : 0, i, k)
                        head = 0; continue
                    }
                    if (ex && dx > 0 && t ~ /^[A-Za-z_][A-Za-z0-9_]*$/) { note(t, "", 2, cond, i, k); continue }
                    ex = 0; un = 0
                    head = (t ~ /^[;()&|{}<>]$/ || t ~ /^(then|else|elif|do)$/) ? 1 : 0
                }
            }
            if (emit == "assign") {
                for (z = 1; z <= nasg; z++)
                    printf "asg\t%s\t%s\t%d\t%d\n", AN[z], AV[z], AE[z], AC[z]
                exit
            }
            for (i = 1; i <= NR; i++) {
                CURLN = i
                cnt = tokenize(LS[i], LM[i])
                for (k = 1; k <= cnt; k++) {
                    start = 0; wrap = ""; CURK = k; CALLPFX = k
                    if (T[k] == "docker" && T[k + 1] == "build") pullnote(k + 2, cnt)
                    else if (T[k] == "docker" && T[k + 1] == "buildx" && T[k + 2] == "build") pullnote(k + 3, cnt)
                    if (T[k] == "docker" && T[k + 1] == "compose") start = k + 2
                    else if (T[k] == "docker-compose") start = k + 1
                    else {
                        nm = T[k]
                        gsub("[\"" q "]", "", nm)
                        sub(/^\$\{?/, "", nm); sub(/\[[@*]\]\}?$/, "", nm); sub(/\}$/, "", nm)
                        if (nm != T[k] && nm ~ /^[A-Za-z_][A-Za-z0-9_]*$/) {
                            vv = varval(nm, i)
                            if (VARHAVE && (vv ~ /^docker[ \t]+compose$/ || vv == "docker-compose")) {
                                start = k + 1; SEEN[AL[VARIDX]] = 1
                            } else if (wrapval(nm, i)) { start = k + 1; wrap = nm }
                        } else if (wrapval(nm, i) && (k == 1 || T[k - 1] ~ /^[;()&|{}<>]$/ ||
                                   T[k - 1] ~ /^(then|else|elif|do)$/)) { start = k + 1; wrap = nm }
                    }
                    if (!start) continue
                    cfh = 0; clr = 0; envodd = ""
                    # The rightmost prefix wins; `env -i` or `env -u COMPOSE_FILE` before the call drops it.
                    for (z = k - 1; z >= 1; z--) {
                        if (T[z] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
                            if (!cfh && T[z] ~ /^COMPOSE_FILE=/) { cfp = T[z]; sub(/^[^=]*=/, "", cfp); gsub("[\"" q "]", "", cfp); cfh = 1 }
                        } else if (T[z] == "env") {
                            for (y = z + 1; y < k && T[y] !~ /^[A-Za-z_][A-Za-z0-9_]*=/; y++) {
                                ty = T[y]; gsub("[\"" q "]", "", ty); tn = T[y + 1]; gsub("[\"" q "]", "", tn)
                                if (ty ~ /^--./ && ty !~ /^--(ignore-environment|unset(=[A-Za-z_][A-Za-z0-9_]*)?)$/ && envodd == "") envodd = ty
                                # A short cluster such as -iv clears; -u, -C or -S takes the rest, or the next word.
                                eu = ""
                                if (ty ~ /^-[^-]/) { eu = substr(ty, 2); if (match(eu, /[uCS]/)) eu = substr(eu, 1, RSTART - 1) "\t" substr(eu, RSTART) }
                                if (ty ~ /^(--ignore-environment|-|--unset=COMPOSE_FILE)$/ || eu ~ /^[^\t]*i/ ||
                                    eu ~ /\tuCOMPOSE_FILE$/ || ((eu ~ /\tu$/ || ty == "--unset") && tn == "COMPOSE_FILE")) clr = 1
                            }
                            break
                        } else if (T[z] !~ ("^[\"" q "]?-") && T[z - 1] !~ ("^[\"" q "]?(-[A-Za-z0-9]*[uCS]|--unset|--chdir|--split-string)[\"" q "]?$")) break
                    }
                    CALLPFX = z + (z >= 1 && T[z] != "env")
                    FSET = ""; BAD = ""; subc = ""; named = 0; defline = 0
                    if (wrap != "") {
                        if (WRAPSPLIT) { bad(wrap " (more than one file set is possible above this line)"); named = 1 }
                        else { FSET = WFSET; BAD = WBAD; named = WNAMED }
                        nwl = split(WLINES, WL, ",")
                        for (z = 1; z <= nwl; z++) { SEEN[WL[z]] = 1; USEDDEF[WL[z]] = 1 }
                    }
                    for (p = start; p <= cnt; p++) {
                        t = T[p]
                        if (t ~ /^[;()}|&<>]$/) break
                        if (t == "-f" || t == "--file") { named = 1; addfile(T[++p]); continue }
                        if (t ~ /^--file=/) { named = 1; addfile(substr(t, 8)); continue }
                        # decision: why-the-guard-reads-no-arrays
                        valslot = (t == "-p" || t == "--project-name" || t == "--env-file" || t == "--profile" ||
                            t == "--project-directory" || t == "--progress" || t == "--ansi" ||
                            t == "--parallel" || t == "-c" || t == "--context")
                        if (named && (arrayword(p) || (valslot && arrayword(p + 1))))
                            out(sprintf("arrword\t%s\t%d\n", script, i), 0)
                        if (t ~ /^-f./) {
                            vv = substr(t, 3); sub(/^=/, "", vv)
                            named = 1; addfile(vv); continue
                        }
                        if (valslot) { p++; continue }
                        if (t ~ /^-/) continue
                        if (t ~ /^[A-Za-z_][A-Za-z0-9_]*=/) continue
                        subc = t; break
                    }
                    if (subc == "" || subc ~ /\$[@*]/) subc = "-"
                    # decision: deploy-builds-pull-their-base
                    if (subc == "build") pullnote(p + 1, cnt)
                    else if (subc ~ /^(up|run|create)$/ && upbuilds(p + 1, cnt, subc == "run")) out(sprintf("nopull\t%s\t%d\tupbuild\n", script, CURLN), 0)
                    # An array or function holding a file set but no subcommand
                    # of its own is judged where it is used, not where it is set.
                    if (wrap == "" && subc == "-") {
                        nm = ""
                        if (T[1] ~ /^[A-Za-z_][A-Za-z0-9_]*=$/ && T[2] == "(") { nm = T[1]; sub(/=$/, "", nm) }
                        else if (T[1] ~ /^[A-Za-z_][A-Za-z0-9_]*$/ && T[2] == "(" && T[3] == ")") nm = T[1]
                        else if (T[1] == "function" && T[2] ~ /^[A-Za-z_][A-Za-z0-9_]*$/) nm = T[2]
                        else if (INFN[i] ~ /^[A-Za-z_][A-Za-z0-9_]*$/) nm = INFN[i]
                        if (nm != "") {
                            nwrap++; WDN[nwrap] = nm; WDL[nwrap] = i; WDC[nwrap] = (LDEP[i] > 0) ? 1 : 0
                            WDF[nwrap] = FSET; WDB[nwrap] = BAD; WDNM[nwrap] = named
                            defline = i
                        }
                    }
                    # A call that inspects or tears down builds nothing, whatever
                    # named its files; a subcommand never read is not judged either.
                    idle = (subc ~ "^(down|ps|logs|config|version|ls|images|top|port|kill|stop|rm|" \
                                    "pause|unpause|events|wait|cp|convert|push|pull|-)$")
                    teardown = (idle && subc != "-")
                    origin = (named ? "-f" : "")
                    if (envodd != "" && !teardown) bad("env " envodd " (an env option this check does not read)")
                    if (!named && cfh) {
                        origin = "COMPOSE_FILE"
                        nsep = split(cfp, SEP, ":")
                        for (z = 1; z <= nsep; z++) addfile(SEP[z])
                    } else if (!named) {
                        vv = varval("COMPOSE_FILE", i)
                        if (clr) { VARHAVE = 0; VARUNREAD = "" }
                        if (VARUNREAD != "") {
                            origin = "COMPOSE_FILE"
                            if (!teardown) bad(VARUNREAD)
                        } else if (VARHAVE && varexp("COMPOSE_FILE", i)) {
                            origin = "COMPOSE_FILE"
                            nsep = split(vv, SEP, ":")
                            for (z = 1; z <= nsep; z++) addfile(SEP[z])
                        } else if (srcln && srcln < i) {
                            origin = "sourced"
                            if (!teardown) bad("COMPOSE_FILE, which " srcpath " (sourced at line " srcln ") may set")
                        } else {
                            origin = "default"
                            nsep = split(defset, SEP, ",")
                            for (z = 1; z <= nsep; z++) if (SEP[z] != "") addfile(SEP[z])
                        }
                    }
                    judged = idle ? 0 : 1
                    # A file this reader could not resolve is a file missing from
                    # the merge, so the rest of the set is not judged either.
                    if (BAD != "") judged = 0
                    builds = (subc ~ /^(build|up|run|create)$/) ? 1 : 0
                    if (FSET != "")
                        out(sprintf("set\t%s\t%d\t%d\t%s\t%s\t%s\t%d\t%d\n", \
                            script, i, judged, origin, subc, FSET, builds, (BAD != "") ? 1 : 0), defline)
                    if (BAD != "") out(sprintf("setbad\t%s\t%d\t%s\n", script, i, BAD), defline)
                    if (FSET != "" || BAD != "" || teardown) for (z = i; z <= LE[i]; z++) SEEN[z] = 1
                }
            }
            if (LEXOPEN) out(sprintf("setbad\t%s\t%d\ta quoted $( ) this reader never saw close\n", script, LEXOPEN), 0)
            for (z = 1; z <= nout; z++)
                if (!OUTD[z] || !USEDDEF[OUTD[z]]) printf "%s", OUTT[z]
            for (i = 1; i <= NR; i++)
                if (!SEEN[i] && mentions(L[i], M[i])) printf "mention\t%s\t%d\n", script, i
        }