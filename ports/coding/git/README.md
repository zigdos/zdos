# Git for ZDOS

Git 2.98: `git.app` in `C:\APPS` (with `git-upload-pack.app` and the other programs that clones run), its helpers and templates in `C:\PROGRAMS\Git`. HTTPS through curl and Mbed TLS (`ports/libs/curl`).

```sh
ports/coding/git/build.sh             # all CPUs
ports/coding/git/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
zig build                             # puts them onto drive C:
```

Sources: Git 2.98.0 in `$ZDOS_PORTS_SRC/git` (`../git` when that variable is unset; `GIT_SRC=...`), only read. The version for ZDOS is taken from `GIT-VERSION-GEN` (`version.c`).

## How it is made

- `build.sh` copies the sources into `build/git/src` and applies `git-zdos.patch`; each CPU builds in a copy of that, `build/git/<arch>`, with `config.mak`. Git's `Makefile` builds it with `zdos-cc` and installs it; programs that Git links to `git.app` are installed as copies.
- `config.mak`: programs end in `.app`; `git.app` finds `PROGRAMS\Git` on its own drive (`RUNTIME_PREFIX`, its folder `APPS`); no Perl, Python, Tcl/Tk, gettext, or iconv; files are read instead of mapped; objects are made by renaming, as FAT has no hard links; the editor is `KILO`, the pager `MORE`.
- `git-zdos.patch`:
  - `git-compat-util.h`: paths with drive letters and `\`, as on Cygwin (`compat/win32/path-utils.h`), `;` between the parts of `PATH`, `ash` as the shell.
  - `run-command.c`: a program found in `PATH` as `NAME.app` or `NAME.APP`, and `.app` files count as programs.

## Using it

- `C:\DOCS\proj` and `/C:/DOCS/proj` both work as paths.
- Remotes over HTTPS (the certificates in `C:\CONF\CACERT.PEM`) and in local folders.
- Hooks and Git's shell scripts (`git submodule` ...) run with `ash`: a file that starts with `#!` runs with its interpreter.

## Not there

- The commands written in Perl or Python (`git send-email`, `git svn`, `git p4`, `git cvsserver` ...).
- Translations of Git's messages.
