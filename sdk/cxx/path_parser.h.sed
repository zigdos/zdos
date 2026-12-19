# libc++'s src/filesystem/path_parser.h with ZDOS paths (path.h.sed)
/^inline bool isSeparator(/,/^}/s|^#if .*|#if 1 /* ZDOS_EDIT 1 */|

# Root names: D:, also as /D: (then / or the end), no \\server
/PosPtr consumeRootName(PosPtr P, PosPtr End)/,/^  }/{
s|^#if .*|#if 1 /* ZDOS_EDIT 2 */|
/consumeNetworkRoot/,/return Ret;/d
}
/PosPtr consumeDriveLetter(PosPtr P, PosPtr End)/,/^  }/{
s|^    if (P < End) {|&\
      if (End - P >= 3 \&\& isSeparator(P[0]) \&\& isDriveLetter(P[1]) \&\& P[2] == ':' \&\& (End - P == 3 \|\| isSeparator(P[3])))\
        return P + 3; /* ZDOS_EDIT 3 */|
s|^      return P - 2;|      return P - End == 3 \&\& isSeparator(P[-2]) ? P - 3 : P - 2; /* ZDOS_EDIT 4 */|
}

# Equal paths are made of equal parts: /D: is given as D:, \ as /
/^    case PS_InRootName:$/{
n
s|^    case PS_InFilenames:|      return RawEntry.size() == 3 ? RawEntry.substr(1) : RawEntry; /* ZDOS_EDIT 6 */\
&|
}
s|^      if (RawEntry\[0\] == '\\\\')|      if (false) /* ZDOS_EDIT 5 */|
