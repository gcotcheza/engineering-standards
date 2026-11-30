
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
            t = "  " $0; p = 0
            while ((i = index(substr(t, p + 1), "DEPLOY_LIB")) > 0) {
                i += p; p = i + 9
                match(substr(t, i), /^[A-Za-z0-9_]+/); w = substr(t, i, RLENGTH)
                b = substr(t, i - 1, 1); b2 = substr(t, i - 2, 2); a = substr(t, i + RLENGTH, 1)
                if (!(w in seam) || b ~ /[A-Za-z0-9_]/ || b == "$" || (b2 == "${" && a == "}")) continue
                bad = 1
            }
        }
        END { exit bad || k <= n }