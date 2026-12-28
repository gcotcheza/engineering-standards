BEGIN { OFS = "\t" }
                $1 == "asg" { print ln, $2, $3, $4, $5 }
                $1 == "wrap" { print "wrap", ln, $2, $3, $4, $5, $6, $7 }