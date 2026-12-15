#!/bin/bash
# acct.sh IMG: the DSL counters, and the total of the block traversal
img=$1
"$(dirname "$0")/zcheck.sh" $img -P -dddd zdos 32 35 54 2>&1 | grep -E "^\s+(used_bytes|compressed_bytes|uncompressed_bytes|used_breakdown\[(HEAD|CHILD)\]|referenced_bytes|unique_bytes) =" | tr -s ' \t' ' '
"$(dirname "$0")/zcheck.sh" $img -P -b zdos 2>&1 | grep -E "bp (allocated|physical|logical)|leak" | tr -s ' \t' ' '
