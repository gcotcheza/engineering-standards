BEGIN { OFS = "\t" }
                $1 == "asg" { print ln, $2, $3, $4, $5 }