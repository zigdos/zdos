# Go for ZDOS

Go 1.27 with `GOOS=zdos`, for x86, x86_64, arm64, and riscv64: a Go on the build computer that makes ZDOS programs, and the Go that runs in ZDOS (`go build`, `run`, `vet`, `get`, `mod`, `gofmt`) as `go.app` and `gofmt.app` in `C:\APPS`, with the rest in `C:\PROGRAMS\GO`. No cgo.

```sh
ports/coding/golang/build.sh             # all CPUs
ports/coding/golang/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
zig build                                # puts them onto drive C:
```

A program for ZDOS, made on the build computer:

```sh
GOOS=zdos GOARCH=amd64 build/golang/goroot/bin/go build -o HELLO.APP .
```

Sources: Go 1.27.4 in `$ZDOS_PORTS_SRC/goroot` (`../goroot` when that variable is unset; `GO_SRC=...`), only read. Building needs a Go on the build computer (`GOROOT_BOOTSTRAP=...`, else the `go` in the `PATH`). Programs carry the Go version as their ZDOS file version (`cmd/link`).

## How it is made

- `build.sh` copies the sources into `build/golang/goroot`, applies `golang-zdos.patch`, and adds `files/`. `make.bash` builds the Go for this computer from it; that Go then builds `cmd/go`, `cmd/gofmt`, and the tools for each `zdos/ARCH`, into `build/golang/ARCH/GO` with the standard library sources.
- `genapi.py`: the ZDOS function tables for Go (`internal/runtime/zdos/api.go`), from `src/kernel/abi.zig`, at each build.
- `genunix/`: the names `golang.org/x/sys/unix` takes from `syscall` (`lib/zdosmod/golang.org/x/sys/unix/names_zdos.go`), at each build.
- `files/`, the files the port adds:
  - `runtime`: threads, futexes, memory in 4 MB arenas, the network poller on ZDOS event queues, signals, CPU faults as panics; `rt0_zdos_*.s` and `sys_zdos_*.s` for each CPU.
  - `internal/runtime/zdos`: the function tables (`genapi.py`).
  - `syscall`, `os`, `net`, `crypto`, `os/user`, `path/filepath`: ZDOS calls under the usual Go names.
  - `cmd/link/internal/ld/zapp.go`: `.APP` files (the header of `sdk/linkers/app-*.ld`, relative relocations).
  - `cmd/go/internal/zdosmod` and `lib/zdosmod`: patched copies of modules, see [Modules](#modules).
- `golang-zdos.patch`: `zdos` as an operating system across the tree (`go/build`, `cmd/dist`, the build tags, the tools); `cmd/go` also looks for its tree in `PROGRAMS\GO` on the drive of `C:\APPS\go.app`.

## Programs

- Paths follow Windows rules, as ZDOS writes them: `C:\DOCS\X.GO`, `\` and `/`; `PATH` lists are separated by `;`.
- Files, folders, programs, pipes, signals (`os/signal`), TCP, UDP, DNS, HTTP, and TLS work; certificates come from the ZDOS certificate store.
- ZDOS libraries (`.ZDL`) without cgo, as DLLs on Windows: `syscall.LoadLibrary`, `GetProcAddress`, and `SyscallN` (up to 8 word-sized arguments). SQLite through `SQLITE.ZDL`: `github.com/zigdos/sqlite-go-zdl`.
- A nil pointer or another fault in Go code is a panic that `recover` catches, on the metal editions. On UEFI and BIOS ZDOS ends the program and reports where; on BIOS, without paging, a nil pointer reads memory instead of faulting.
- A goroutine in a loop without calls is preempted (for the garbage collector and the scheduler) on the metal editions, within 10 to 20 ms; on UEFI and BIOS it keeps its thread until it calls a function.
- CPU profiles (`runtime/pprof`, `go test -cpuprofile`) on the metal editions, sampled as often as the cores tick.
- `go version -m FILE.APP` shows how a program was built and its modules.
- Programs need ZDOS 0.3 or later.
- `go` uses its own toolchain only (`GOTOOLCHAIN=local` in `go.env`): no toolchain for `zdos` can be downloaded, so a module that needs a newer Go stops with that message.
- `386`: a Pentium 4 or later (SSE2); `GO386=softfloat` for a Pentium II or III.

## Modules

Most modules build unchanged. For those that know other systems only, `go` makes a patched copy in `GOMODCACHE/cache/zdos`; the download and `go.sum` stay as they are, and `vendor` folders work too.

- By itself (`cmd/go/internal/zdosmod/guess.go`): a package that uses what only its Linux files have sees ZDOS as Linux.
- By rules, in `lib/zdosmod/MODULE/RULES` with files to add; the rules are described in `cmd/go/internal/zdosmod/zdosmod.go`.
- `golang.org/x/sys/unix` is a ZDOS version there, with the Linux names: terminals, locks, mapped files, polling, serial ports.
- `GOZDOSMOD=off` turns all this off.

Tested in ZDOS: `gin`, `fiber`, `gorilla/websocket`, `grpc`, `gnet`, `nats`, `bbolt`, `badger`, `pebble`, `goleveldb`, `bleve`, SQLite by `ncruces/go-sqlite3`, `go-git`, `sftp` and `x/crypto/ssh`, `fsnotify`, `gopsutil`, `viper`, `zap`, `logrus`, `excelize`, `goja`, `wazero`, `flock`, `fatih/color`, and `x/term`.

Not possible: modules that need cgo (`mattn/go-sqlite3`, GTK, OpenCV, OpenGL); `modernc.org/sqlite`, made for each system (`sqlite-go-zdl` or `ncruces/go-sqlite3` instead); `ebiten`, containers, WireGuard.

## Not there

- Mapped files are copies in memory: each takes the file size in RAM, and writes by other programs don't show.
- On arm64 tracebacks don't follow frame pointers: UEFI firmware interrupts write right below the stack pointer, where Go keeps one.

Limits of ZDOS that programs meet: 128 environment variables of up to 4096 bytes, 256 handles a program, 128 sockets in all (`SOCKETS=` in `SYSTEM.CFG` allows up to 4096), 4096 bytes of arguments (`go` passes its tools response files), and 64 MB for a program file.

Tests: `tests/ports/go-tests.py`.
