
        # A name bash puts together from quoted, escaped or empty-parameter pieces.
        function whole(t) { gsub(/\$?["']|\\|\$([0-9@*]|\{[0-9@*]\})/, "", t); return t }
        function flush(   y) { for (y = 1; y <= nj; y++) scan(whole(J[y])); nj = 0 }
        function scan(t,   p, i, w, b, b2, a) {
            t = "  " t; p = 0
            while ((i = index(substr(t, p + 1), "DEPLOY_LIB")) > 0) {
                i += p; p = i + 9
                match(substr(t, i), /^[A-Za-z0-9_]+/); w = substr(t, i, RLENGTH)
                b = substr(t, i - 1, 1); b2 = substr(t, i - 2, 2); a = substr(t, i + RLENGTH, 1)
                if (!(w in seam) || b ~ /[A-Za-z0-9_]/ || b == "$" || (b2 == "${" && a == "}")) continue
                bad = 1
            }
        }
        BEGIN {
            n = split(ENVIRON["BLOCK"], want, "\n"); k = helper ? 1 : n + 1
            seam["DEPLOY_LIB"]; seam["DEPLOY_LIB_TEST_CLONE"]; seam["DEPLOY_LIB_HARNESS"]
        }
        k <= n {
            v = $0
            gsub(/[ \t]+/, " ", v)
            sub(/^ /, "", v)
            sub(/ $/, "", v)
            if (v ~ /^#/) next
            if (v != want[k]) { bad = 1; exit }
            k++
            next
        }
        {
            scan($0)
            # Joined from each line on: a comment's own trailing \ joins nothing, and must not hide a name.
            t = $0; match(t, /\\*$/); more = RLENGTH % 2
            if (more) t = substr(t, 1, length(t) - 1)
            for (y = 1; y <= nj; y++) J[y] = J[y] t
            J[++nj] = t
            if (!more) flush()
        }
        END { flush(); exit bad || k <= n }