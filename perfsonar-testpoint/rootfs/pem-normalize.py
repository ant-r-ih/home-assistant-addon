#!/usr/bin/env python3
"""PEM text from an add-on option (stdin) -> PEM file content (stdout).

The configuration form of Home Assistant is a one-line field: a PEM pasted
there loses its line breaks (or gets spaces instead). Every BEGIN/END block is
rebuilt with the base64 wrapped at 64 columns. A block with header lines
(Proc-Type/DEK-Info of a traditional encrypted key) is kept as given if it
still has its line breaks, else it cannot be rebuilt (exit 2): use PKCS#8
(openssl pkcs8 -topk8) or paste it in YAML mode.
Exit 1: no PEM block; 3: not base64.
"""
import re
import sys

text = sys.stdin.read()
blocks = re.findall(r"-----BEGIN ([A-Z0-9 ]+)-----(.*?)-----END \1-----", text, re.S)
if not blocks:
    sys.exit(1)
out = []
for label, body in blocks:
    if ":" in body:
        if "\n" not in body.strip():
            sys.exit(2)
        out.append(f"-----BEGIN {label}-----{body}-----END {label}-----\n")
        continue
    b64 = re.sub(r"\s+", "", body)
    if not re.fullmatch(r"[A-Za-z0-9+/]+=*", b64):
        sys.exit(3)
    lines = "\n".join(b64[i:i + 64] for i in range(0, len(b64), 64))
    out.append(f"-----BEGIN {label}-----\n{lines}\n-----END {label}-----\n")
sys.stdout.write("".join(out))
