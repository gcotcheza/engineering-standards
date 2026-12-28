BEGIN { OFS = "\t" }
                $1 == "asg" { print ln, $2, $3, $4, $5, src }
                $1 == "wrap" { print "wrap", ln, $2, $3, $4, $5, $6, $7 }
                $1 == "def" { print "def", ln, $2, $3 }
                $1 == "asgbad" { print "part", ln, src }