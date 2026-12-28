
        function pad(c, n,   s, i) { s = ""; for (i = 0; i < n; i++) s = s c; return s }
        # A word without its quotes and backslashes.
        function bare(t) { gsub("[\"" q "\\\\]", "", t); return t }
        # Whether a word at j stands where a command starts: after ; & | ( { f() or a CMDKW keyword.
        function cmdpos(s, j,   p) {
            p = substr(s, 1, j - 1); sub(/[ \t]+$/, "", p)
            if (p == "" || p ~ /[;&|({]$/) return 1
            if (p ~ /[A-Za-z0-9_-][ \t]*\([ \t]*\)$/) return 1
            sub(/time[ \t]+-p$/, "time", p)
            return (substr(s, j - 1, 1) ~ /[ \t]/ && p ~ ("(^|[ \t;&|(])" CMDKW "$"))
        }
        # Where a ${ } in double quotes, its text from j, closes on its line: its own "..." are its quotes and
        # a ' is a plain character. 0 when it holds a $( , ${, backtick or bare {, or no } closes it.
        function quotedbrace(s, j,   n, c, dq) {
            n = length(s); dq = 0
            for (; j <= n; j++) {
                c = substr(s, j, 1)
                if (c == "\\") { j++; continue }
                if (c == "`" || c == "{" || (c == "$" && index("({", substr(s, j + 1, 1)))) return 0
                if (c == "\"") dq = !dq
                else if (c == "}" && !dq) return j
            }
            return 0
        }
        function escaped(s, j,   k) { for (k = j - 1; k >= 1 && substr(s, k, 1) == "\\"; k--) ; return (j - k) % 2 == 0 }
        # Whether the [ at j on line i opens an array subscript: name[ where an assignment may stand. 2 where
        # bash surely reads one, 1 where it may read a plain word instead (SUBUNSURE), 0 where it reads none.
        function subscript(s, j, i,   p, c) {
            p = substr(s, 1, j - 1)
            if (!match(p, /[A-Za-z_][A-Za-z0-9_]*$/)) return 0
            p = substr(p, 1, RSTART - 1); c = substr(p, length(p), 1)
            if (p != "" && (c !~ /[ \t;&|()]/ || escaped(p, length(p)))) return 0
            while (match(p, /[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=[^ \t;&|(){}<>]*[ \t]+$/)) p = substr(p, 1, RSTART - 1)
            if (!(p ~ /\)[ \t]+$/ || cmdpos(p, length(p) + 1))) return 0
            return surepos(p, i) ? 2 : 1
        }
        # Whether a command surely starts after p: a case pattern's ) lex saw, or an unescaped ; & | (, or a
        # { or keyword that is a word of its own where a command surely starts, or a line no \ continues.
        function surepos(p, i,   c) {
            if (p ~ /\)[ \t]+$/) { sub(/[ \t]+$/, "", p); return (PATI == i && PATJ == length(p)) }
            sub(/[ \t]+$/, "", p); sub(/time[ \t]+-p$/, "time", p)
            if (p == "") return !LINECONT
            c = substr(p, length(p), 1)
            if (c ~ /[;&|(]/) return !escaped(p, length(p))
            if (!match(p, ("(^|[ \t;&|(])(\\{|" CMDKW ")$"))) return 0
            return surepos(substr(p, RSTART, 1) ~ /[ \t;&|(]/ ? substr(p, 1, RSTART) : "", i)
        }
        # A shape the reader cannot follow: the script is refused at that line, not passed.
        function unread(ln, why) { if (!((ln, why) in LXS)) { LXS[ln, why]; nlx++; LXL[nlx] = ln; LXW[nlx] = why } }
        # Whether the (( whose second ( is at i,j is arithmetic: bash says so only when )) closes it.
        function isarith(i, j,   n, c, d, sq, dq) {
            d = 0; sq = 0; dq = 0
            for (j++; i <= NR; i++) {
                n = length(L[i])
                for (; j <= n; j++) {
                    c = substr(L[i], j, 1)
                    if (sq) { if (c == q) sq = 0; continue }
                    if (c == "\\") { j++; continue }
                    if (c == "\"") { dq = !dq; continue }
                    if (dq) continue
                    if (c == q) sq = 1
                    else if (c == "(") d++
                    else if (c == ")") { if (!d) return (substr(L[i], j + 1, 1) == ")"); d-- }
                }
                j = 1
            }
            return 0
        }
        # What a backtick's text is once its own level of backslashes is gone.
        function unescape(s, dq,   j, n, c, o) {
            o = ""; n = length(s)
            for (j = 1; j <= n; j++) {
                c = substr(s, j, 1)
                if (c == "\\" && (index("\\$`", substr(s, j + 1, 1)) || (dq && substr(s, j + 1, 1) == "\"")) && j < n) c = substr(s, ++j, 1)
                o = o c
            }
            return o
        }
        # Rewrites the backtick at i,j and its closer in L as $( ), so one reader follows both. BTEND is
        # the closer's line; 0 is returned when nothing closes it.
        function backtick(i, j, dq,   e, k, n, c, z) {
            k = j + 1
            for (e = i; e <= NR; e++) {
                n = length(L[e])
                for (; k <= n; k++) {
                    c = substr(L[e], k, 1)
                    if (c == "\\") k++
                    else if (c == "`") break
                }
                if (k <= n && c == "`") break
                k = 1
            }
            if (e > NR) return 0
            BTEND = e
            # The blank before ) keeps a last \ from escaping it, and `(x)` from reading as $((x)).
            L[e] = (e == i ? substr(L[i], 1, j - 1) "$(" unescape(substr(L[i], j + 1, k - j - 1), dq) \
                : unescape(substr(L[e], 1, k - 1), dq)) " )" substr(L[e], k + 1)
            if (e > i) L[i] = substr(L[i], 1, j - 1) "$(" unescape(substr(L[i], j + 1), dq)
            for (z = i + 1; z < e; z++) L[z] = unescape(L[z], dq)
            return 1
        }
        # An open context: c a $( ), a arithmetic, b a ${ }, s a $[ ] or name[ ]. Only c holds comments, cases
        # and here-documents. RD counts its open ( or [ and CS its open cases, both 0 again when it closes;
        # RQ is the line of the double quote that resumes then.
        function push(ty, i) { RN++; CTX[RN] = ty; RQ[RN] = 0; RU[RN] = 0; RL[RN] = i; RB[RN] = BTEND; BTEND = 0 }
        # The here-document delimiter at j, read as bash reads a word: HW, HQ quoted, HB unreadable.
        function delimiter(line, j,   n, c, k, from) {
            HW = ""; HQ = 0; HB = 0; n = length(line)
            while (substr(line, j, 1) ~ /[ \t]/) j++
            from = j; HFROM = j
            for (; j <= n; j++) {
                c = substr(line, j, 1)
                if (c ~ /[ \t;&|()<>]/) break
                if (c == "`" || (c == "$" && index("({[\"" q, substr(line, j + 1, 1)) && j < n)) { HB = 1; break }
                if (c == "\\") {
                    HQ = 1
                    if (j == n) { HB = 1; break }
                    HW = HW substr(line, ++j, 1)
                } else if (c == q || c == "\"") {
                    HQ = 1
                    for (k = j + 1; k <= n && substr(line, k, 1) != c; k++) {
                        if (c == "\"" && substr(line, k, 1) == "\\" && k < n && index("\\$`\"", substr(line, k + 1, 1))) k++
                        HW = HW substr(line, k, 1)
                    }
                    if (k > n) { HB = 1; break }
                    j = k
                } else HW = HW c
            }
            if (j == from) HB = 1
            return j
        }
        # An unquoted here-document runs the backticks in its body; their text is kept for tickcalls().
        function bodyticks(s, i,   j, n, c, seg) {
            seg = ""; n = length(s)
            for (j = 1; j <= n; j++) {
                c = substr(s, j, 1)
                if (c == "\\") { if (HTICK) seg = seg substr(s, j, 2); j++; continue }
                if (c == "`") { HTICK = !HTICK; seg = seg " "; continue }
                if (HTICK) seg = seg c
            }
            if (seg ~ /[^ \t]/) { nseg++; SEGT[nseg] = seg; SEGL[nseg] = i }
        }
        function names(seg, nm) { return (seg ~ ("(^|[^A-Za-z0-9_-])" nm "[^A-Za-z0-9_-]")) }
        # Backticks in a here-document that name a compose call, or a helper of one, are not read.
        function tickcalls(   y, z, hit) {
            for (y = 1; y <= nseg; y++) {
                hit = (SEGT[y] ~ /docker|COMPOSE_FILE/ || names(SEGT[y], HNAME))
                for (z = 1; z <= nwrap; z++) if (names(SEGT[y], WDN[z])) hit = 1
                for (z = 1; z <= nasg; z++) if (AV[z] ~ CALLTEXT && names(SEGT[y], AN[z])) hit = 1
                if (hit) unread(SEGL[y], "a call in backticks inside a here-document, which this reader does not read")
            }
        }
        # C code, S single-quoted, D double-quoted, N comment, H heredoc body.
        # A $( inside double quotes is code again until its own ), then quoted; a ( in
        # ${ } or a case pattern ) does not count, and one left open is LEXOPEN.
        # decision: t9-reader-follows-bash-or-refuses
        function lex(   i, line, n, m, j, k, y, c, st, nh, body, cont, HD, HT, HX, HL, HR, tok, ns, CL, OPL, w, a, ql, carry) {
            carry = ""; st = 0; ns = 0; LEXOPEN = 0; RN = 0; CTX[0] = "c"; BTEND = 0; nh = 0; body = 0
            for (i = 1; i <= NR; i++) {
                LINECONT = cont; line = L[i]; n = length(line); m = ""; cont = 0
                if (body) {
                    M[i] = pad("H", n)
                    # Bash joins a line ending in an odd \ to the next before it looks for the closing word.
                    line = carry line; carry = ""
                    match(L[i], /\\*$/)
                    if (!HX[body] && RLENGTH % 2) { carry = substr(line, 1, length(line) - 1); continue }
                    tok = line; if (HT[body]) sub(/^\t+/, "", tok)
                    if (tok == HD[body]) { HTICK = 0; if (++body > nh) { nh = 0; body = 0 } }
                    else {
                        if (HR[body] && index(tok, HD[body]) == 1 && index(substr(tok, length(HD[body]) + 1), ")"))
                            unread(i, "a here-document its $( ) may close, which bash versions read differently")
                        if (!HX[body]) bodyticks(line, i)
                    }
                    continue
                }
                j = 1
                while (j <= n) {
                    c = substr(line, j, 1)
                    if (st == 1) { m = m "S"; if (c == q) st = 0; j++; continue }
                    if (st == 3) {
                        if (c == "\\" && j < n) { m = m "SS"; j += 2; continue }
                        m = m "S"; if (c == q) st = 0; j++; continue
                    }
                    if (c == "`") {
                        if (backtick(i, j, st == 2)) { line = L[i]; n = length(line); continue }
                        unread(i, "a backtick this reader never saw close")
                        m = m (st == 2 ? "D" : "C"); j++; continue
                    }
                    if (st == 2) {
                        if (c == "\\" && j < n) { m = m "DD"; j += 2; continue }
                        if (c == "$" && substr(line, j + 1, 1) == "$") { m = m "DD"; j += 2; continue }
                        if (c == "$" && substr(line, j + 1, 1) == "{" && (k = quotedbrace(line, j + 2))) { m = m pad("D", k - j + 1); j = k + 1; continue }
                        if (c == "$" && substr(line, j + 1, 1) == "(") {
                            push((substr(line, j + 2, 1) == "(" && isarith(i, j + 2)) ? "a" : "c", i)
                            RQ[RN] = ql; ns++; OPL[ns] = i
                            st = 0; m = m "CC"; j += 2; continue
                        }
                        m = m "D"; if (c == "\"") st = 0; j++; continue
                    }
                    pe = PATEND
                    if (c !~ /[ \t]/) PATEND = 0
                    if (c == "\\") { if (j < n) { m = m "CC"; j += 2 } else { m = m "C"; j++; cont = 1 } continue }
                    if (c == "$" && substr(line, j + 1, 1) == "$") { m = m "CC"; j += 2; continue }
                    if (c == "$" && substr(line, j + 1, 1) == q) { st = 3; ql = i; m = m "CS"; j += 2; continue }
                    if (c == q) { st = 1; ql = i; m = m "S"; j++; continue }
                    if (c == "\"") { st = 2; ql = i; m = m "D"; j++; continue }
                    if (c == "#" && CTX[RN] == "c" && (j == 1 || substr(line, j - 1, 1) ~ /[ \t;&|(]/)) {
                        for (y = 1; y <= RN; y++) if (RB[y] == i) unread(i, "a comment inside backticks, which ends where they close")
                        m = m pad("N", n - j + 1); j = n + 1; continue
                    }
                    if (substr(line, j, 3) == "<<<") { m = m "CCC"; j += 3; continue }
                    if (substr(line, j, 2) == "<<" && CTX[RN] == "c") {
                        a = (substr(line, j + 2, 1) == "-")
                        k = delimiter(line, j + 2 + a)
                        if (HB) unread(i, "a here-document delimiter this reader cannot read")
                        else { nh++; HD[nh] = HW; HT[nh] = a; HX[nh] = HQ; HL[nh] = i; HR[nh] = RN }
                        m = m pad("C", HFROM - j) pad(HQ ? "S" : "C", k - HFROM); j = k; continue
                    }
                    if (c == "$" && substr(line, j + 1, 1) == "(") {
                        push((substr(line, j + 2, 1) == "(" && isarith(i, j + 2)) ? "a" : "c", i)
                        m = m "CC"; j += 2; continue
                    }
                    if (c == "$" && substr(line, j + 1, 1) == "{") { push("b", i); m = m "CC"; j += 2; continue }
                    if (CTX[RN] == "b") { if (c == "}") RN--; m = m "C"; j++; continue }
                    if (c == "$" && substr(line, j + 1, 1) == "[") { push("s", i); m = m "CC"; j += 2; continue }
                    if (CTX[RN] == "s") {
                        if (RU[RN] && (substr(line, j, 2) == "<<" || c ~ /[()]/ || (c == "#" && substr(line, j - 1, 1) ~ /[ \t]/)))
                            unread(i, SUBUNSURE)
                        if (c == "[") RD[RN]++
                        else if (c == "]") { if (RD[RN]) RD[RN]--; else RN-- }
                        m = m "C"; j++; continue
                    }
                    if (c == "[" && (y = subscript(line, j, i))) { w = CTX[RN]; push("s", i); RU[RN] = (y == 1 && w == "c"); m = m "C"; j++; continue }
                    if (c == "(" && CTX[RN] == "c" && substr(line, j + 1, 1) == "(" && isarith(i, j + 1)) {
                        push("a", i)
                        m = m "C"; j++; continue
                    }
                    if (RN && CTX[RN] == "c" && (cmdpos(line, j) || pe)) {
                        w = substr(line, j, 4); a = substr(line, j + 4, 1)
                        if (w == "case" && (a == "" || a ~ /[ \t]/)) { CS[RN]++; CL[RN "," CS[RN]] = RD[RN] }
                        else if (w == "esac" && CS[RN] && (a == "" || a ~ /[ \t;&|)]/)) CS[RN]--
                    }
                    if (c == "(") RD[RN]++
                    else if (c == ")" && RN) {
                        # A command starts straight after a case pattern's ).
                        if (CS[RN] && CL[RN "," CS[RN]] == RD[RN]) { PATEND = 1; PATI = i; PATJ = j }
                        else if (RD[RN]) RD[RN]--
                        else { if (RQ[RN]) { ns--; st = 2; ql = RQ[RN] }; RN-- }
                    }
                    # At the top a ) that closes no ( ends a case pattern.
                    else if (c == ")") { if (RD[0]) RD[0]--; else { PATI = i; PATJ = j } }
                    m = m "C"; j++
                }
                M[i] = m
                if (CTX[RN] == "s" && RU[RN]) unread(i, SUBUNSURE)
                # The bodies start after the first newline that ends a command line, not one a quote, \ or ${ } spans.
                if (nh && !st && !cont && CTX[RN] == "c") {
                    for (y = 1; y <= nh; y++)
                        if (HR[y] != RN) unread(HL[y], "a here-document whose $( ) opens or closes before its body")
                    body = 1
                }
            }
            if (nh) unread(HL[body ? body : 1], "a here-document this reader never saw close")
            if (ns) LEXOPEN = OPL[1]
            else if (st) unread(ql, "a quote this reader never saw close")
            else if (RN) unread(RL[1], "a $( ), ${ } or [ ] this reader never saw close")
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
        # Is nm assigned in more than one file? For a sourced array, read where it was built: more than once?
        function mixed(nm,   z, f, n) {
            for (z = 1; z <= nasg; z++) {
                if (AN[z] != nm || AE[z] == 2) continue
                if (n && (AF[z] != f || (WSRC == 2 && nm != "COMPOSE_FILE"))) return 1
                f = AF[z]; n = 1
            }
            return 0
        }
        # The value a call reads: the assignments above it, in order. An
        # unconditional one replaces what is possible, one inside a branch adds
        # to it, and two possible values are not a value (VARSPLIT). One a followed helper
        # reads (HM) and more than one file assigns has every value it is given, in any order.
        function varval(nm, ln,   z, poss, np, S, mix) {
            S = sprintf("%c", 1)
            mix = 0
            if (HM) { HREAD[nm]; mix = mixed(nm) }
            poss = ""; np = 0; VARHAVE = 0; VARSPLIT = 0; VARIDX = 0; VARUNREAD = ""
            for (z = 1; z <= nasg; z++) {
                if (AN[z] != nm || own(z)) continue
                # A call inside a block or function runs after the lines below it too.
                if (!mix && !above(z, ln)) { if (nm == "COMPOSE_FILE" && LDEP[ln] && VARUNREAD == "") VARUNREAD = CFBELOW; continue }
                if (nm == "COMPOSE_FILE" && AC[z]) VARUNREAD = CFUNREAD
                if (AE[z] == 2) continue
                VARHAVE = 1; VARIDX = z
                if (!AC[z] && (!mix || !np)) { poss = AV[z]; np = 1; continue }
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
        # adding to it. Two possible file sets are not a file set. A call inside a function runs after
        # the lines below it, and one of a sourced helper counts every definition, wherever it stands.
        function wrapval(nm, ln,   z, np, S, key, poss, all, nd, nr) {
            S = sprintf("%c", 1)
            poss = ""; np = 0; nd = 0; nr = 0
            WRAPHAVE = 0; WRAPSPLIT = 0; WFSET = ""; WBAD = ""; WNAMED = 0; WLINES = ""; WSRC = 0
            all = infn(ln)
            for (z = 1; z <= nwrap; z++) if (WDS[z] && WDN[z] == nm) all = 1
            for (z = 1; z <= ndef; z++) if (DN[z] == nm && (all || DL[z] < ln)) { nd++; nr += DR[z] }
            for (z = 1; z <= nwrap; z++) {
                if (WDL[z] == ln || (WDL[z] > ln && !all) || WDN[z] != nm) continue
                WRAPHAVE = 1
                WLINES = WLINES (WLINES ? "," : "") WDL[z]
                key = WDF[z] S WDB[z] S WDNM[z]
                if (!WDC[z]) { poss = key; np = 1 }
                else if (index(S poss S, S key S) == 0) { poss = poss (np ? S : "") key; np++ }
                WFSET = WDF[z]; WBAD = WDB[z]; WNAMED = WDNM[z]
                if (WDS[z]) WSRC = WDS[z]
            }
            # A definition not read as a wrapper, such as one after && or ||, may be the one that runs.
            DEFSPLIT = (nr < nd)
            WRAPSPLIT = (np > 1 || DEFSPLIT)
            return WRAPHAVE
        }
        # Where the redirect that ends at token z starts, its descriptor included; z when none does.
        function redirect(z,   y) {
            y = z - 1
            if (T[y] == "&" && T[y - 1] ~ /^[<>]$/) y--
            if (y < 1 || T[y] !~ /^[<>]$/) return z
            while (T[y - 1] ~ /^[<>]$/) y--
            if (T[y - 1] ~ /^[0-9]+$/ && TPOS[y - 1] + length(T[y - 1]) == TPOS[y]) y--
            return y - 1
        }
        # Whether token k is a command word: first, after a separator or keyword, or after its own
        # assignments and redirects.
        function cmdword(k,   z, y) {
            for (z = k - 1; z >= 1; z = y) {
                y = redirect(z)
                if (y == z && T[z] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) y--
                if (y == z) break
            }
            return (z < 1 || T[z] ~ ("^([;()&|{}<>]|" CMDKW ")$"))
        }
        # Every definition of a function, or of an array that holds a compose call; DR says calls() read it.
        function defs(   i, k, cnt, nm) {
            for (i = 1; i <= NR; i = LE[i] + 1) {
                cnt = tokenize(LS[i], LM[i])
                for (k = 1; k <= cnt; k++) {
                    # Read wherever it stands: local, declare and export define an array too.
                    if (T[k + 1] != "(" || T[k - 1] == "function") {
                        if (T[k] != "function" || !cmdword(k)) continue
                        nm = T[k + 1]
                    } else if (T[k + 2] == ")") nm = T[k]
                    else if (T[k] ~ /^[A-Za-z_][A-Za-z0-9_]*=$/ && substr(LS[i], TPOS[k]) ~ CALLTEXT) {
                        nm = T[k]; sub(/=$/, "", nm)
                    } else continue
                    ndef++; DN[ndef] = nm; DL[ndef] = i; DR[ndef] = 0; DS[ndef] = 0
                }
            }
        }
        # Whether this file itself assigns nm, as a sourced file's assignments carry the file they come from.
        function filled(nm,   z) { for (z = 1; z <= nasg; z++) if (AN[z] == nm && AF[z] == "") return 1; return 0 }
        # The wrapper just read at line i is the definition of nm that stands there, or last above it.
        function defread(nm, i,   z) {
            for (z = ndef; z >= 1; z--) if (!DS[z] && DN[z] == nm && DL[z] <= i) { DR[z] = 1; return }
        }
        # The variable the command word at k spells, "" when it is none. REND is its last token, and ROP
        # is its text when its ${ } holds more than the name.
        function reference(k, cnt,   t) {
            t = T[k]; REND = k; ROP = ""
            if (t == "$" && T[k + 1] == "{") {
                t = "${"; REND = k + 1
                while (REND < cnt && T[REND] != "}") { REND++; t = t (REND > k + 2 ? " " : "") T[REND] }
            }
            t = bare(t); sub(/ \}$/, "}", t)
            if (t ~ /^\$[A-Za-z_][A-Za-z0-9_]*$/) return substr(t, 2)
            if (t !~ /^\$\{[A-Za-z_][^}]*\}$/) return ""
            t = substr(t, 3, length(t) - 3); sub(/\[[@*]\]$/, "", t)
            if (t !~ /^[A-Za-z_][A-Za-z0-9_]*$/) { ROP = t; sub(/[^A-Za-z0-9_].*$/, "", t) }
            return t
        }
        # A build through a name no wrapper was read for, as the reason to refuse it; "" when it is no compose call.
        function unreadhelper(nm, ref,   z) {
            if (ref) {
                if (ROP ~ CALLTEXT) return "a build through " nm ", which holds a compose call in a string this reader does not read (write the call out, or keep it in an array)"
                for (z = 1; z <= nasg; z++) if (AN[z] == nm && AV[z] ~ CALLTEXT)
                    return "a build through " nm ", which holds a compose call in a string this reader does not read (write the call out, or keep it in an array)"
            }
            if (nm !~ ("^" HNAME "$") || (!ref && nm in FNREAD && !DEFSPLIT)) return ""
            # A function defined here or in a sourced file, called with no build written out.
            if (!ref && !HBLIT) for (z = 1; z <= ndef; z++) if (DN[z] == nm) return ""
            return "a build through " nm ", which nothing read above this line defines as a compose call"
        }
        # The function whose body line i is, or opens.
        function fnname(i) {
            if (T[1] ~ /^[A-Za-z_][A-Za-z0-9_]*$/ && T[2] == "(" && T[3] == ")") return T[1]
            if (T[1] == "function" && T[2] ~ /^[A-Za-z_][A-Za-z0-9_]*$/) return T[2]
            return (INFN[i] ~ /^[A-Za-z_][A-Za-z0-9_]*$/) ? INFN[i] : ""
        }
        # Whether line i, the one last tokenized, is in a function of any name or opens one.
        function infn(i) {
            return (INFN[i] != "" || T[1] == "function" || (T[2] == "(" && T[3] == ")"))
        }
        function valopt(t) {
            return (t ~ /^(-p|--project-name|--env-file|--profile|--project-directory|--progress|--ansi|--parallel|-c|--context)$/)
        }
        # May the call of a helper at k build? Its first word that is no compose option says so, and one
        # the shell puts together at run time may.
        function helperbuilds(k, cnt,   p, t) {
            for (p = k + 1; p <= cnt; p++) {
                t = bare(T[p])
                if (t ~ /^[0-9]+$/ && T[p + 1] ~ /^[<>]$/) continue
                if (t ~ /^[<>]$/) { while (T[p + 1] ~ /^[<>&]$/) p++; p++; continue }
                if (t !~ /^-/) break
                if (valopt(t) || t ~ /^(-f|--file)$/) p++
            }
            if (p > cnt) return 0
            HBLIT = (t ~ /^(build|up|run|create)$/)
            return (t == "build" || t == "{" || t ~ /\$/ || (t ~ /^(up|run|create)$/ && upbuilds(p + 1, cnt, t == "run")))
        }
        # A sourced helper holds its -f words unread: it reads its variables at the call (HM), and a
        # variable the call itself sets is one more value.
        function sourcedfiles(   nw, W, z, v) {
            split("", HREAD); HM = 1
            nw = split(WFSET, W, sprintf("%c", 1))
            for (z = 1; z <= nw; z++) addfile(W[z])
            HM = 0
            for (z = CALLPFX; z < CURK; z++) {
                v = T[z]; sub(/=.*$/, "", v)
                if (v != T[z] && v in HREAD) bad(wrap " (more than one file set is possible: this call sets " v ")")
            }
        }
        # A compose file is named by its basename here, but a directory written
        # out must be this root: `-f infra/x.yml` is not the x.yml beside it.
        # A directory the script computes from its own path is this root; one
        # only the environment names is not a directory this check can resolve.
        function addfile(v,   b, d) {
            if (emit == "assign") { FSET = FSET (FSET == "" ? "" : sprintf("%c", 1)) v; return }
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
            CFMIXED = "COMPOSE_FILE (more than one file set is possible: more than one file assigns it)"
            CMDKW = "(then|do|else|elif|if|while|until|!|time|coproc)"
            HNAME = "([A-Za-z0-9_-]*[_-])?(dc|DC|compose|COMPOSE)"
            CALLTEXT = "docker[ \t-]+compose"
            SUBUNSURE = "a name[ that bash may read as a plain word, holding text a plain word reads differently"
            while (prefile != "" && (getline pl < prefile) > 0) {
                npf = split(pl, PF, "\t")
                if (PF[1] == "part") { npart++; PTL[npart] = PF[2] + 0; PTF[npart] = PF[3] }
                else if (PF[1] == "def") { ndef++; DL[ndef] = PF[2] + 0; DN[ndef] = PF[3]; DR[ndef] = PF[4] + 0; DS[ndef] = 1 }
                else if (PF[1] == "wrap") {
                    nwrap++; WDL[nwrap] = PF[2] + 0; WDN[nwrap] = PF[3]; WDC[nwrap] = PF[4] + 0; WDNM[nwrap] = PF[5] + 0
                    WDS[nwrap] = PF[6] + 0; WDB[nwrap] = PF[7]; WDF[nwrap] = PF[8]
                } else if (npf >= 5) { note(PF[2], PF[3], PF[4], PF[5], PF[1]); AF[nasg] = PF[6] }
            }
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
            }
            defs()
            # The first pass reads the wrappers, so the second knows one defined below the function that calls it.
            PASS = 1; calls()
            if (emit != "assign") {
                nout = 0; split("", SEEN); split("", USEDDEF)
                PASS = 2; calls()
            }
            tickcalls()
            report()
        }
        function calls() {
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
                        nm = reference(k, cnt); ref = (nm != "")
                        if (!ref) nm = bare(T[k])
                        if (ref && ROP == "") {
                            vv = varval(nm, i)
                            if (VARHAVE && (vv ~ /^docker[ \t]+compose$/ || vv == "docker-compose")) {
                                start = REND + 1; SEEN[AL[VARIDX]] = 1
                            }
                        }
                        # The name in its own definition, dc ( ), is no call.
                        if (T[k + 1] == "(") continue
                        if (!start && ROP == "" && (ref || nm != T[k] || cmdword(k)) && wrapval(nm, i)) { start = REND + 1; wrap = nm }
                        if (!start && cmdword(k) && helperbuilds(REND, cnt)) {
                            why = unreadhelper(nm, ref)
                            if (why != "") out(sprintf("setbad\t%s\t%d\t%s\n", script, i, why), 0)
                        }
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
                        else if (WSRC && emit != "assign") { BAD = WBAD; named = WNAMED; sourcedfiles() }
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
                        valslot = valopt(t)
                        if (named && (arrayword(p) || (valslot && arrayword(p + 1)))) {
                            out(sprintf("arrword\t%s\t%d\n", script, i), 0)
                            if (emit == "assign") bad("an array word among its compose options")
                        }
                        if (t ~ /^-f./) {
                            vv = substr(t, 3); sub(/^=/, "", vv)
                            named = 1; addfile(vv); continue
                        }
                        if (valslot) { p++; continue }
                        if (t ~ /^-/) continue
                        if (t ~ /^[A-Za-z_][A-Za-z0-9_]*=/) continue
                        subc = t; break
                    }
                    passes = (subc ~ /\$[@*]/)
                    if (subc == "" || passes) subc = "-"
                    else if (subc ~ /^(build|up|run|create)$/) {
                        FNREAD[fnname(i)]
                        if (emit != "assign") defread(fnname(i), i)
                    }
                    # decision: deploy-builds-pull-their-base
                    if (subc == "build") pullnote(p + 1, cnt)
                    else if (subc ~ /^(up|run|create)$/ && upbuilds(p + 1, cnt, subc == "run")) out(sprintf("nopull\t%s\t%d\tupbuild\n", script, CURLN), 0)
                    # An array or function holding a file set but no subcommand
                    # of its own is judged where it is used, not where it is set.
                    # A function that hands its words to another wrapper is one too.
                    # The list a call stands in is set by its own NAME=( ), wherever that stands on the line.
                    for (za = k - 1; za > 1 && T[za] !~ /^[;&|(){}]$/; za--) ;
                    anm = (T[za] == "(" && T[za - 1] ~ /^[A-Za-z_][A-Za-z0-9_]*=$/) ? T[za - 1] : ""; sub(/=$/, "", anm)
                    # decision: t9-reader-follows-bash-or-refuses
                    copy = (wrap != "" && !passes && anm != "" && za == k - 1)
                    if (copy && !filled(wrap)) {
                        if (T[REND + 1] != ")") bad(anm " (a copy of " wrap " with words added, which this file does not fill)")
                        else if (emit == "assign") bad(anm " (a copy of " wrap ", which this file does not fill)")
                        else { out(sprintf("lanecopy\t%s\t%d\t%s\t%s\n", script, i, anm, wrap), 0); SEEN[i] = 1; copy = -1 }
                    }
                    if (subc == "-" && copy >= 0 && (wrap == "" || passes || copy)) {
                        nm = ""; arr = 0
                        if (anm != "") { nm = anm; arr = 1 }
                        else nm = fnname(i)
                        if (emit == "assign" && nm != "") {
                            if (!named && cfh) { named = 1; gsub(/:/, sprintf("%c", 1), cfp); FSET = cfp }
                            if (clr || envodd != "") bad("an env option before its call")
                            v = nm "\t" (LDEP[i] > 0) "\t" named "\t" (arr ? 2 : 1) "\t" BAD
                            gsub(/\t/, " ", FSET); printf "wrap\t%s\t%s\n", v, FSET
                        }
                        if (nm != "") {
                            defline = i
                            if (PASS == 1) {
                                nwrap++; WDN[nwrap] = nm; WDL[nwrap] = i; WDC[nwrap] = (LDEP[i] > 0) ? 1 : 0
                                WDF[nwrap] = FSET; WDB[nwrap] = BAD; WDNM[nwrap] = named; WDS[nwrap] = 0
                                defread(nm, i)
                            }
                        }
                    }
                    if (emit == "assign") continue
                    if (subc ~ /^(build|up|run|create)$/)
                        for (z = 1; z <= npart; z++) if (PTL[z] <= i || infn(i)) PTU[z] = 1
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
                        HM = (wrap != "" && WSRC)
                        vv = varval("COMPOSE_FILE", i); HM = 0
                        if (VARSPLIT && VARUNREAD == "") VARUNREAD = CFMIXED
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
                    # A sourced helper this reader could not resolve stops only a call that may build.
                    if (wrap != "" && WSRC && BAD != "" && (idle || subc ~ /^(exec|start|restart|attach)$/)) { FSET = ""; BAD = "" }
                    # Two possible file sets stop only a call that may build, not a tear-down written out.
                    if (wrap != "" && WRAPSPLIT && teardown) sub(/^[^;]*\(more than one file set is possible above this line\)(; )?/, "", BAD)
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
        }
        function report() {
            if (emit == "assign") {
                for (z = 1; z <= ndef; z++) printf "def\t%s\t%d\n", DN[z], DR[z]
                if (nlx || LEXOPEN) print "asgbad"
                return
            }
            for (z = 1; z <= npart; z++)
                if (PTU[z]) out(sprintf("setbad\t%s\t%d\t%s, sourced here, which this reader can read only in part, before a call that may build\n", script, PTL[z], PTF[z]), 0)
            for (z = 1; z <= nlx; z++) out(sprintf("setbad\t%s\t%d\t%s\n", script, LXL[z], LXW[z]), 0)
            if (LEXOPEN) out(sprintf("setbad\t%s\t%d\ta quoted $( ) this reader never saw close\n", script, LEXOPEN), 0)
            for (z = 1; z <= nout; z++)
                if (!OUTD[z] || !USEDDEF[OUTD[z]]) printf "%s", OUTT[z]
            for (i = 1; i <= NR; i++)
                if (!SEEN[i] && mentions(L[i], M[i])) printf "mention\t%s\t%d\n", script, i
        }