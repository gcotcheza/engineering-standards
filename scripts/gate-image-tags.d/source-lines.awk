{ sub(/\r$/, "") }
        /^[ \t]*(\.|source)[ \t]+[^ \t]/ {
            v = $0
            sub(/^[ \t]*(\.|source)[ \t]+/, "", v)
            if (v !~ /\$\(/) sub(/[ \t].*$/, "", v)
            sub(/[ \t]*$/, "", v)
            gsub(/["']/, "", v)
            printf "%d\t%s\n", NR, v
        }