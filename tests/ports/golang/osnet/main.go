// osnet: the standard library on ZDOS; prints a line a test, at the end the count of failures
package main

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"math/big"
	"net"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"os/user"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"runtime/pprof"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

var failed int

// A nil dereference: a runtime error recover catches
var nothing *struct{ n int }

func nilPointer() (err error) {
	defer func() {
		r := recover()
		e, ok := r.(runtime.Error)
		if !ok || !strings.Contains(e.Error(), "nil pointer") {
			err = fmt.Errorf("recovered %v", r)
		}
	}()
	nothing.n++
	return errors.New("no fault")
}

func test(name string, f func() error) {
	start := time.Now()
	dog := time.AfterFunc(20*time.Second, func() {
		b := make([]byte, 1<<20)
		fmt.Printf("STUCK %s\n%s\n", name, b[:runtime.Stack(b, true)])
		os.Exit(9)
	})
	defer dog.Stop()
	err := func() (err error) {
		defer func() {
			if r := recover(); r != nil {
				err = fmt.Errorf("panic: %v", r)
			}
		}()
		return f()
	}()
	if err != nil {
		failed++
		fmt.Printf("FAIL %s: %v\n", name, err)
		return
	}
	fmt.Printf("ok   %s (%d ms)\n", name, time.Since(start).Milliseconds())
}

func want(ok bool, f string, a ...any) error {
	if ok {
		return nil
	}
	return fmt.Errorf(f, a...)
}

func child() {
	switch os.Args[2] {
	case "echo":
		wd, _ := os.Getwd()
		fmt.Printf("%q|%s|%s\n", os.Args[3:], os.Getenv("gotest"), wd)
	case "cat":
		n, _ := io.Copy(os.Stdout, os.Stdin)
		fmt.Fprintf(os.Stderr, "copied %d\n", n)
		os.Exit(7)
	case "sleep":
		time.Sleep(time.Minute)
	}
}

func main() {
	if len(os.Args) > 2 && os.Args[1] == "-child" {
		child()
		return
	}
	self, _ := os.Executable()
	wd, _ := os.Getwd()
	fmt.Println(runtime.GOOS, runtime.GOARCH, runtime.Version(), runtime.NumCPU(), "cores,", self, "in", wd)
	dir := filepath.Join(os.TempDir(), "gotest")
	if len(os.Args) > 1 {
		dir = filepath.Join(os.Args[1], "gotest")
	}
	os.RemoveAll(dir)

	// Faults, preemption, and profiling need the ZDOS fault handler: the
	// metal editions (not 386, BIOS only: there a nil pointer reads
	// memory)
	if runtime.GOARCH != "386" {
		test("nil pointer", nilPointer)
		test("nil pointers in 4 goroutines at once", func() error {
			errs := make(chan error, 4)
			for i := 0; i < 4; i++ {
				go func() { errs <- nilPointer() }()
			}
			for i := 0; i < 4; i++ {
				if err := <-errs; err != nil {
					return err
				}
			}
			return nil
		})

		test("preemption: the GC beside a loop without calls", func() error {
			var stop atomic.Bool
			defer stop.Store(true)
			go func() {
				for !stop.Load() {
				}
			}()
			time.Sleep(20 * time.Millisecond)
			done := make(chan struct{})
			go func() {
				runtime.GC()
				close(done)
			}()
			select {
			case <-done:
				return nil
			case <-time.After(5 * time.Second):
				return errors.New("the GC waited for the loop")
			}
		})

		test("CPU profile", func() error {
			var buf bytes.Buffer
			if err := pprof.StartCPUProfile(&buf); err != nil {
				return err
			}
			sum := 0
			for end := time.Now().Add(300 * time.Millisecond); time.Now().Before(end); {
				for i := 0; i < 100000; i++ {
					sum += i
				}
			}
			pprof.StopCPUProfile()
			// gzipped protobuf: function names come only with samples
			z, err := gzip.NewReader(&buf)
			if err != nil {
				return err
			}
			data, err := io.ReadAll(z)
			if err != nil {
				return err
			}
			if !bytes.Contains(data, []byte("main.")) {
				return fmt.Errorf("no samples (%d)", sum)
			}
			return nil
		})
	}

	test("files", func() error {
		if err := os.MkdirAll(filepath.Join(dir, "a", "b"), 0o755); err != nil {
			return err
		}
		p := filepath.Join(dir, "a", "Hello.txt")
		data := bytes.Repeat([]byte("0123456789abcdef"), 10000)
		if err := os.WriteFile(p, data, 0o644); err != nil {
			return err
		}
		b, err := os.ReadFile(p)
		if err != nil || !bytes.Equal(b, data) {
			return fmt.Errorf("read %d %v", len(b), err)
		}
		f, err := os.OpenFile(p, os.O_APPEND|os.O_RDWR, 0)
		if err != nil {
			return err
		}
		defer f.Close()
		f.Write([]byte("END"))
		three := make([]byte, 3)
		f.ReadAt(three, int64(len(data)))
		if string(three) != "END" {
			return fmt.Errorf("append %q", three)
		}
		if err := f.Truncate(5); err != nil {
			return err
		}
		st, err := f.Stat()
		if err != nil || st.Size() != 5 {
			return fmt.Errorf("stat %v %v", st, err)
		}
		if d := time.Since(st.ModTime()); d > time.Minute || d < -time.Minute {
			return fmt.Errorf("modified %v, now %v", st.ModTime(), time.Now())
		}
		when := time.Date(2001, 2, 3, 4, 5, 6, 0, time.UTC)
		if err := os.Chtimes(p, when, when); err != nil {
			return err
		}
		if st, _ = os.Stat(p); !st.ModTime().Equal(when) {
			return fmt.Errorf("chtimes: %v", st.ModTime())
		}
		_, err = os.OpenFile(p, os.O_CREATE|os.O_EXCL|os.O_RDWR, 0o600)
		if !errors.Is(err, fs.ErrExist) {
			return fmt.Errorf("O_EXCL: %v", err)
		}
		_, err = os.Open(filepath.Join(dir, "nothing"))
		return want(errors.Is(err, fs.ErrNotExist), "missing: %v", err)
	})
	test("rename, walk, remove", func() error {
		a, b := filepath.Join(dir, "a", "one"), filepath.Join(dir, "a", "two")
		os.WriteFile(a, []byte("1"), 0o644)
		os.WriteFile(b, []byte("2"), 0o644)
		if err := os.Rename(a, b); err != nil {
			return err
		}
		if x, _ := os.ReadFile(b); string(x) != "1" {
			return fmt.Errorf("renamed has %q", x)
		}
		var names []string
		err := filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
			r, _ := filepath.Rel(dir, p)
			names = append(names, r)
			return err
		})
		if err != nil || strings.ToUpper(strings.Join(names, " ")) != `. A A\HELLO.TXT A\B A\TWO` {
			return fmt.Errorf("walk %q %v", names, err)
		}
		m, _ := filepath.Glob(filepath.Join(dir, "a", "*.txt"))
		if len(m) != 1 {
			return fmt.Errorf("glob %q", m)
		}
		if err := os.Remove(filepath.Join(dir, "a")); err == nil {
			return errors.New("removed a full folder")
		}
		if err := os.RemoveAll(filepath.Join(dir, "a")); err != nil {
			return err
		}
		_, err = os.Stat(filepath.Join(dir, "a"))
		return want(errors.Is(err, fs.ErrNotExist), "still there: %v", err)
	})
	test("modes", func() error {
		p := filepath.Join(dir, "run")
		if err := os.WriteFile(p, nil, 0o777); err != nil {
			return err
		}
		st, err := os.Stat(p)
		if err != nil {
			return err
		}
		return want(st.Mode()&0o100 != 0 || wd[:2] != dir[:2], "%v", st.Mode())
	})
	test("root", func() error {
		r, err := os.OpenRoot(dir)
		if err != nil {
			return err
		}
		defer r.Close()
		f, err := r.Create("inside")
		if err != nil {
			return err
		}
		f.Close()
		_, err = r.Open(`..\outside`)
		return want(err != nil, "left the root")
	})
	test("paths", func() error {
		abs, err := filepath.Abs("x")
		return want(err == nil && filepath.IsAbs(abs) && filepath.Join("a", "b") == `a\b` &&
			filepath.Clean(`c:/a/../b`) == `c:\b` && filepath.VolumeName(abs) == wd[:2], "%q %v", abs, err)
	})
	test("user", func() error {
		u, err := user.Current()
		if err != nil {
			return err
		}
		return want(u.Uid == "0" && u.HomeDir != "", "%+v", u)
	})
	test("goroutines and the GC", func() error {
		var wg sync.WaitGroup
		var sum atomic.Int64
		for i := range 2000 {
			wg.Add(1)
			go func() {
				defer wg.Done()
				m := map[int][]byte{}
				for j := range 50 {
					m[j] = make([]byte, 100+i%900)
				}
				sum.Add(int64(len(m)))
				runtime.Gosched()
			}()
		}
		wg.Wait()
		runtime.GC()
		debug.FreeOSMemory()
		var s runtime.MemStats
		runtime.ReadMemStats(&s)
		return want(sum.Load() == 100000 && s.NumGC > 0, "%d, %d GCs", sum.Load(), s.NumGC)
	})
	test("timers", func() error {
		start := time.Now()
		ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
		defer cancel()
		<-ctx.Done()
		d := time.Since(start)
		return want(d >= 50*time.Millisecond && d < 500*time.Millisecond, "%v", d)
	})
	test("programs", func() error {
		c := exec.Command(self, "-child", "echo", "two words", `q"uote`, "", `back\`, `a b\`)
		c.Env = append(os.Environ(), "GOTEST=yes")
		c.Dir = dir
		out, err := c.CombinedOutput()
		w := fmt.Sprintf("%q|yes|%s\n", []string{"two words", `q"uote`, "", `back\`, `a b\`}, dir)
		if err != nil || !strings.EqualFold(string(out), w) {
			return fmt.Errorf("%s%s %v", out, w, err)
		}
		c = exec.Command(self, "-child", "cat")
		big := strings.Repeat("a line of text\n", 20000)
		c.Stdin = strings.NewReader(big)
		var o, e bytes.Buffer
		c.Stdout, c.Stderr = &o, &e
		err = c.Run()
		x, _ := err.(*exec.ExitError)
		if x == nil || x.ExitCode() != 7 || o.String() != big || e.String() != "copied 300000\n" {
			return fmt.Errorf("%v, %d bytes, %q", err, o.Len(), e.String())
		}
		ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
		defer cancel()
		start := time.Now()
		err = exec.CommandContext(ctx, self, "-child", "sleep").Run()
		return want(err != nil && time.Since(start) < 5*time.Second, "kill: %v after %v", err, time.Since(start))
	})
	test("look path", func() error {
		p, err := exec.LookPath("ash")
		if err != nil {
			return err
		}
		out, err := exec.Command(p, "-c", "echo from ash").Output()
		return want(strings.TrimSpace(string(out)) == "from ash", "%q %v", out, err)
	})
	test("signals", func() error {
		c := make(chan os.Signal, 1)
		signal.Notify(c, syscall.SIGUSR1)
		defer signal.Stop(c)
		for range 3 {
			if err := syscall.Kill(os.Getpid(), syscall.SIGUSR1); err != nil {
				return err
			}
			select {
			case s := <-c:
				if s != syscall.SIGUSR1 {
					return fmt.Errorf("got %v", s)
				}
			case <-time.After(2 * time.Second):
				return errors.New("no signal")
			}
		}
		return nil
	})
	test("pipe closed while read", func() error {
		r, w, err := os.Pipe()
		if err != nil {
			return err
		}
		defer w.Close()
		done := make(chan error, 1)
		go func() { _, err := r.Read(make([]byte, 1)); done <- err }()
		time.Sleep(50 * time.Millisecond)
		r.Close()
		select {
		case err := <-done:
			return want(errors.Is(err, os.ErrClosed), "%v", err)
		case <-time.After(2 * time.Second):
			return errors.New("still reading")
		}
	})
	test("interfaces", func() error {
		i, err := net.Interfaces()
		if err != nil {
			return err
		}
		for _, x := range i {
			a, _ := x.Addrs()
			fmt.Println("    ", x.Name, x.HardwareAddr, x.Flags, a)
		}
		return want(len(i) > 0, "none")
	})
	test("udp", func() error {
		s, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			return err
		}
		defer s.Close()
		c, err := net.Dial("udp", s.LocalAddr().String())
		if err != nil {
			return err
		}
		defer c.Close()
		c.Write([]byte("ping"))
		b := make([]byte, 10)
		s.SetReadDeadline(time.Now().Add(2 * time.Second))
		n, from, err := s.ReadFrom(b)
		if err != nil || string(b[:n]) != "ping" || from.String() != c.LocalAddr().String() {
			return fmt.Errorf("%q %v %v", b[:n], from, err)
		}
		s.SetReadDeadline(time.Now().Add(50 * time.Millisecond))
		_, _, err = s.ReadFrom(b)
		return want(errors.Is(err, os.ErrDeadlineExceeded), "deadline: %v", err)
	})
	test("http, 20 clients", func() error {
		l, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			return err
		}
		body := strings.Repeat("ZDOS ", 50000)
		srv := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			b, _ := io.ReadAll(r.Body)
			fmt.Fprintf(w, "%s %s %x\n%s", r.Method, r.URL.Path, sha256.Sum256(b), body)
		})}
		go srv.Serve(l)
		defer srv.Close()
		errs := make(chan error, 20)
		for i := range 20 {
			go func() {
				post := bytes.Repeat([]byte{byte(i)}, 100000)
				r, err := http.Post(fmt.Sprintf("http://%s/%d", l.Addr(), i), "text/plain", bytes.NewReader(post))
				if err != nil {
					errs <- err
					return
				}
				defer r.Body.Close()
				b, err := io.ReadAll(r.Body)
				w := fmt.Sprintf("POST /%d %x\n%s", i, sha256.Sum256(post), body)
				errs <- want(err == nil && string(b) == w, "%d: %d bytes of %d, %v", i, len(b), len(w), err)
			}()
		}
		for range 20 {
			if e := <-errs; e != nil {
				err = e
			}
		}
		return err
	})
	test("tls", func() error {
		key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err != nil {
			return err
		}
		t := &x509.Certificate{SerialNumber: big.NewInt(1), DNSNames: []string{"zdos"},
			NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour), IsCA: true, BasicConstraintsValid: true}
		der, err := x509.CreateCertificate(rand.Reader, t, t, &key.PublicKey, key)
		if err != nil {
			return err
		}
		cert, _ := x509.ParseCertificate(der)
		l, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: key}}})
		if err != nil {
			return err
		}
		defer l.Close()
		go func() {
			if c, err := l.Accept(); err == nil {
				io.Copy(c, c)
				c.Close()
			}
		}()
		pool := x509.NewCertPool()
		pool.AddCert(cert)
		c, err := tls.Dial("tcp", l.Addr().String(), &tls.Config{RootCAs: pool, ServerName: "zdos"})
		if err != nil {
			return err
		}
		defer c.Close()
		fmt.Fprintln(c, "secret")
		s, err := bufio.NewReader(c).ReadString('\n')
		return want(s == "secret\n", "%q %v", s, err)
	})
	test("connection refused", func() error {
		_, err := net.DialTimeout("tcp", "127.0.0.1:9", 3*time.Second)
		return want(errors.Is(err, syscall.ECONNREFUSED), "%v", err)
	})
	if len(os.Args) > 2 && os.Args[2] == "net" {
		test("dns", func() error {
			a, err := net.LookupHost("example.com")
			if err != nil {
				return err
			}
			return want(len(a) > 0, "none")
		})
		test("https", func() error {
			r, err := http.Get("https://example.com/")
			if err != nil {
				return err
			}
			defer r.Body.Close()
			b, err := io.ReadAll(r.Body)
			return want(r.StatusCode == 200 && len(b) > 100, "%s %d %v", r.Status, len(b), err)
		})
	}
	test("random", func() error {
		a, b := make([]byte, 16), make([]byte, 16)
		rand.Read(a)
		rand.Read(b)
		return want(!bytes.Equal(a, b), "%s", hex.EncodeToString(a))
	})
	os.RemoveAll(dir)
	fmt.Println("failed:", failed)
	if failed > 0 {
		os.Exit(1)
	}
}
