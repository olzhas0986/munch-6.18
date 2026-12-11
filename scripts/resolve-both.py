#!/usr/bin/env python3
# Resolve every conflict block in the given files as "theirs, then ours" (both sides kept).
import sys, re
pat = re.compile(r"^<<<<<<< [^\n]*\n(.*?)^=======$\n(.*?)^>>>>>>> [^\n]*\n", re.S | re.M)
for p in sys.argv[1:]:
    s = open(p).read()
    s = pat.sub(lambda m: m.group(2) + m.group(1), s)
    assert '<<<<<<<' not in s, p
    open(p, 'w').write(s)
