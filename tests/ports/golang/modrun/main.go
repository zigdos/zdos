// modrun DIR [NAME...]: popular modules in use on ZDOS
package main

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"slices"
	"strings"
	"time"

	"github.com/blevesearch/bleve/v2"
	"github.com/cockroachdb/pebble"
	"github.com/dgraph-io/badger/v4"
	"github.com/dop251/goja"
	"github.com/fatih/color"
	"github.com/fsnotify/fsnotify"
	"github.com/gin-gonic/gin"
	"github.com/go-git/go-git/v5"
	"github.com/go-git/go-git/v5/plumbing/object"
	"github.com/gofiber/fiber/v2"
	"github.com/gofrs/flock"
	"github.com/gorilla/websocket"
	"github.com/mattn/go-isatty"
	"github.com/nats-io/nats-server/v2/server"
	"github.com/nats-io/nats.go"
	_ "github.com/ncruces/go-sqlite3/driver"
	"github.com/panjf2000/gnet/v2"
	"github.com/pkg/sftp"
	"github.com/shirou/gopsutil/v4/cpu"
	"github.com/shirou/gopsutil/v4/mem"
	"github.com/sirupsen/logrus"
	"github.com/spf13/viper"
	"github.com/syndtr/goleveldb/leveldb"
	"github.com/tetratelabs/wazero"
	"github.com/xuri/excelize/v2"
	"go.etcd.io/bbolt"
	"go.uber.org/zap"
	"golang.org/x/crypto/ssh"
	"golang.org/x/term"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
	"google.golang.org/grpc/health"
	healthpb "google.golang.org/grpc/health/grpc_health_v1"
)

func want(ok bool, f string, a ...any) error {
	if ok {
		return nil
	}
	return fmt.Errorf(f, a...)
}

type echo struct {
	gnet.BuiltinEventEngine
	up chan gnet.Engine
}

func (e *echo) OnBoot(g gnet.Engine) gnet.Action { e.up <- g; return gnet.None }
func (e *echo) OnTraffic(c gnet.Conn) gnet.Action {
	b, _ := c.Next(-1)
	c.Write(b)
	return gnet.None
}

var dir string

var tests = []struct {
	name string
	f    func() error
}{
	{"isatty, color, term", func() error {
		color.NoColor = false
		s := color.GreenString("green")
		w, h, err := term.GetSize(1)
		fmt.Println("    ", s, isatty.IsTerminal(1), w, h, err)
		return want(strings.Contains(s, "\x1b[32m") && (!isatty.IsTerminal(1) || w >= 40 && h >= 20), "%q", s)
	}},
	{"gin", func() error {
		gin.SetMode(gin.ReleaseMode)
		r := gin.New()
		r.Use(gin.Recovery())
		r.GET("/hi/:name", func(c *gin.Context) { c.JSON(200, gin.H{"hi": c.Param("name")}) })
		s := httptest.NewServer(r)
		defer s.Close()
		a, err := http.Get(s.URL + "/hi/zdos")
		if err != nil {
			return err
		}
		b, _ := io.ReadAll(a.Body)
		return want(string(b) == `{"hi":"zdos"}`, "%s", b)
	}},
	{"fiber", func() error {
		app := fiber.New(fiber.Config{DisableStartupMessage: true})
		app.Get("/", func(c *fiber.Ctx) error { return c.SendString("fiber") })
		l, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			return err
		}
		go app.Listener(l)
		defer app.Shutdown()
		a, err := http.Get("http://" + l.Addr().String())
		if err != nil {
			return err
		}
		b, _ := io.ReadAll(a.Body)
		return want(string(b) == "fiber", "%s", b)
	}},
	{"websocket", func() error {
		up := websocket.Upgrader{}
		s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			c, err := up.Upgrade(w, r, nil)
			if err != nil {
				return
			}
			defer c.Close()
			t, b, _ := c.ReadMessage()
			c.WriteMessage(t, append([]byte("echo "), b...))
		}))
		defer s.Close()
		c, _, err := websocket.DefaultDialer.Dial("ws"+s.URL[4:], nil)
		if err != nil {
			return err
		}
		defer c.Close()
		c.WriteMessage(websocket.TextMessage, []byte("x"))
		_, b, err := c.ReadMessage()
		return want(string(b) == "echo x", "%s %v", b, err)
	}},
	{"bbolt", func() error {
		p := filepath.Join(dir, "bolt.db")
		for round := range 3 {
			db, err := bbolt.Open(p, 0o600, &bbolt.Options{Timeout: time.Second})
			if err != nil {
				return err
			}
			for i := range 20 {
				if err := db.Update(func(tx *bbolt.Tx) error {
					b, err := tx.CreateBucketIfNotExists([]byte("b"))
					if err != nil {
						return err
					}
					for j := range 100 {
						if err := b.Put(fmt.Appendf(nil, "%d-%d-%d", round, i, j), bytes.Repeat([]byte{byte(j)}, 200)); err != nil {
							return err
						}
					}
					return nil
				}); err != nil {
					return err
				}
			}
			n := 0
			err = db.View(func(tx *bbolt.Tx) error {
				return tx.Bucket([]byte("b")).ForEach(func(k, v []byte) error { n++; return nil })
			})
			if e := db.View(func(tx *bbolt.Tx) error {
				for e := range tx.Check() {
					return e
				}
				return nil
			}); e != nil {
				return e
			}
			db.Close()
			if err != nil || n != (round+1)*2000 {
				return fmt.Errorf("round %d: %d %v", round, n, err)
			}
		}
		return nil
	}},
	{"leveldb", func() error {
		for round := range 2 {
			db, err := leveldb.OpenFile(filepath.Join(dir, "level"), nil)
			if err != nil {
				return err
			}
			for i := range 2000 {
				db.Put(fmt.Appendf(nil, "%d-%d", round, i), bytes.Repeat([]byte("v"), 100), nil)
			}
			v, err := db.Get([]byte("0-1999"), nil)
			if err != nil || len(v) != 100 {
				return fmt.Errorf("%d %v", len(v), err)
			}
			if err := db.CompactRange(struct{ Start, Limit []byte }{}); err != nil {
				return err
			}
			db.Close()
		}
		return nil
	}},
	{"pebble", func() error {
		for round := range 2 {
			db, err := pebble.Open(filepath.Join(dir, "pebble"), &pebble.Options{Logger: quiet{}})
			if err != nil {
				return err
			}
			for i := range 1000 {
				if err := db.Set(fmt.Appendf(nil, "%d-%d", round, i), []byte("v"), pebble.NoSync); err != nil {
					return err
				}
			}
			if err := db.Flush(); err != nil {
				return err
			}
			v, c, err := db.Get([]byte("0-999"))
			if err != nil || string(v) != "v" {
				return fmt.Errorf("%q %v", v, err)
			}
			c.Close()
			if err := db.Close(); err != nil {
				return err
			}
		}
		return nil
	}},
	{"badger", func() error {
		for round := range 2 {
			o := badger.DefaultOptions(filepath.Join(dir, "badger")).WithLogger(nil).WithValueLogFileSize(4 << 20).WithMemTableSize(8 << 20).WithValueThreshold(1 << 16).WithNumMemtables(2).WithBlockCacheSize(4 << 20)
			db, err := badger.Open(o)
			if err != nil {
				return err
			}
			if err := db.Update(func(t *badger.Txn) error { return t.Set(fmt.Appendf(nil, "k%d", round), []byte("v")) }); err != nil {
				return err
			}
			err = db.View(func(t *badger.Txn) error {
				i, err := t.Get([]byte("k0"))
				if err != nil {
					return err
				}
				return i.Value(func(v []byte) error { return want(string(v) == "v", "%q", v) })
			})
			if e := db.Close(); err != nil || e != nil {
				return fmt.Errorf("round %d: %v %v", round, err, e)
			}
		}
		return nil
	}},
	{"bleve", func() error {
		x, err := bleve.New(filepath.Join(dir, "bleve"), bleve.NewIndexMapping())
		if err != nil {
			return err
		}
		defer x.Close()
		x.Index("1", map[string]string{"t": "zdos runs go programs"})
		x.Index("2", map[string]string{"t": "something else"})
		r, err := x.Search(bleve.NewSearchRequest(bleve.NewMatchQuery("programs")))
		if err != nil {
			return err
		}
		return want(r.Total == 1 && r.Hits[0].ID == "1", "%v", r)
	}},
	{"sqlite (ncruces)", func() error {
		for range 2 {
			db, err := sql.Open("sqlite3", "file:"+filepath.ToSlash(filepath.Join(dir, "lite.db")))
			if err != nil {
				return err
			}
			if _, err = db.Exec("create table if not exists t(a integer, b text)"); err != nil {
				return err
			}
			if _, err = db.Exec("insert into t values(1, 'one'), (2, 'two')"); err != nil {
				return err
			}
			var s string
			if err = db.QueryRow("select group_concat(b, ',') from (select distinct b from t order by a)").Scan(&s); err != nil || s != "one,two" {
				return fmt.Errorf("%q %v", s, err)
			}
			db.Close()
		}
		return nil
	}},
	{"flock", func() error {
		p := filepath.Join(dir, "lock")
		a, b := flock.New(p), flock.New(p)
		x, e1 := a.TryLock()
		y, e2 := b.TryLock()
		a.Unlock()
		z, e3 := b.TryLock()
		b.Unlock()
		return want(x && !y && z, "%v %v %v %v", x, y, z, errors.Join(e1, e2, e3))
	}},
	{"logrus, zap", func() error {
		p := filepath.Join(dir, "log.txt")
		c := zap.NewProductionConfig()
		c.OutputPaths = []string{p}
		l, err := c.Build()
		if err != nil {
			return err
		}
		l.Info("zap here")
		l.Sync()
		f, _ := os.OpenFile(p, os.O_APPEND|os.O_WRONLY, 0)
		g := logrus.New()
		g.SetOutput(f)
		g.Info("logrus here")
		f.Close()
		b, _ := os.ReadFile(p)
		return want(strings.Contains(string(b), "zap here") && strings.Contains(string(b), "logrus here"), "%s", b)
	}},
	{"viper", func() error {
		p := filepath.Join(dir, "conf.yaml")
		os.WriteFile(p, []byte("a:\n  b: 7\n"), 0o644)
		v := viper.New()
		v.SetConfigFile(p)
		if err := v.ReadInConfig(); err != nil {
			return err
		}
		return want(v.GetInt("a.b") == 7, "%v", v.AllSettings())
	}},
	{"fsnotify", func() error {
		w, err := fsnotify.NewWatcher()
		if err != nil {
			return err
		}
		defer w.Close()
		if err := w.Add(dir); err != nil {
			return err
		}
		p := filepath.Join(dir, "seen.txt")
		go os.WriteFile(p, []byte("x"), 0o644)
		for {
			select {
			case e := <-w.Events:
				if e.Name == p {
					return nil
				}
			case err := <-w.Errors:
				return err
			case <-time.After(3 * time.Second):
				return errors.New("no event")
			}
		}
	}},
	{"gopsutil", func() error {
		m, err := mem.VirtualMemory()
		n, err2 := cpu.Counts(true)
		fmt.Println("    ", m, n)
		return want(err == nil && err2 == nil && m.Total > 0 && n > 0, "%v %v %v %v", m, err, n, err2)
	}},
	{"gnet", func() error {
		e := &echo{up: make(chan gnet.Engine, 1)}
		done := make(chan error, 1)
		go func() { done <- gnet.Run(e, "tcp://127.0.0.1:9077") }()
		select {
		case g := <-e.up:
			defer g.Stop(context.Background())
		case err := <-done:
			return err
		case <-time.After(3 * time.Second):
			return errors.New("didn't start")
		}
		c, err := net.Dial("tcp", "127.0.0.1:9077")
		if err != nil {
			return err
		}
		defer c.Close()
		c.SetDeadline(time.Now().Add(3 * time.Second))
		c.Write([]byte("hello"))
		b := make([]byte, 5)
		_, err = io.ReadFull(c, b)
		return want(string(b) == "hello", "%q %v", b, err)
	}},
	{"grpc", func() error {
		l, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			return err
		}
		s := grpc.NewServer()
		healthpb.RegisterHealthServer(s, health.NewServer())
		go s.Serve(l)
		defer s.Stop()
		c, err := grpc.NewClient(l.Addr().String(), grpc.WithTransportCredentials(insecure.NewCredentials()))
		if err != nil {
			return err
		}
		defer c.Close()
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		r, err := healthpb.NewHealthClient(c).Check(ctx, &healthpb.HealthCheckRequest{})
		return want(err == nil && r.Status == healthpb.HealthCheckResponse_SERVING, "%v %v", r, err)
	}},
	{"nats, client and server", func() error {
		s, err := server.NewServer(&server.Options{Host: "127.0.0.1", Port: -1, NoSigs: true, NoLog: true, JetStream: true, StoreDir: filepath.Join(dir, "nats")})
		if err != nil {
			return err
		}
		go s.Start()
		defer s.Shutdown()
		if !s.ReadyForConnections(5 * time.Second) {
			return errors.New("not ready")
		}
		c, err := nats.Connect(s.ClientURL())
		if err != nil {
			return err
		}
		defer c.Close()
		sub, _ := c.SubscribeSync("x")
		c.Publish("x", []byte("msg"))
		m, err := sub.NextMsg(2 * time.Second)
		return want(err == nil && string(m.Data) == "msg", "%v", err)
	}},
	{"ssh, sftp", func() error {
		key, err := signer()
		if err != nil {
			return err
		}
		l, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			return err
		}
		defer l.Close()
		go serveSFTP(l, key)
		c, err := ssh.Dial("tcp", l.Addr().String(), &ssh.ClientConfig{User: "u", Auth: []ssh.AuthMethod{ssh.Password("p")}, HostKeyCallback: ssh.InsecureIgnoreHostKey()})
		if err != nil {
			return err
		}
		defer c.Close()
		f, err := sftp.NewClient(c)
		if err != nil {
			return err
		}
		defer f.Close()
		p := filepath.ToSlash(filepath.Join(dir, "sftp.bin"))
		w, err := f.Create(p)
		if err != nil {
			return fmt.Errorf("create %s: %v", p, err)
		}
		data := bytes.Repeat([]byte("sftp"), 50000)
		if _, err := w.Write(data); err != nil {
			return err
		}
		w.Close()
		b, err := os.ReadFile(filepath.Join(dir, "sftp.bin"))
		if err != nil || !bytes.Equal(b, data) {
			return fmt.Errorf("%d %v", len(b), err)
		}
		list, err := f.ReadDir(filepath.ToSlash(dir))
		return want(err == nil && len(list) > 0, "%v", err)
	}},
	{"git", func() error {
		d := filepath.Join(dir, "repo")
		r, err := git.PlainInit(d, false)
		if err != nil {
			return err
		}
		os.WriteFile(filepath.Join(d, "a.txt"), []byte("a"), 0o644)
		w, err := r.Worktree()
		if err != nil {
			return err
		}
		if _, err := w.Add("a.txt"); err != nil {
			return err
		}
		h, err := w.Commit("first", &git.CommitOptions{Author: &object.Signature{Name: "n", Email: "e", When: time.Now()}})
		if err != nil {
			return err
		}
		st, err := w.Status()
		c, err2 := r.CommitObject(h)
		return want(err == nil && err2 == nil && st.IsClean() && c.Message == "first", "%v %v %v", st, err, err2)
	}},
	{"excelize", func() error {
		p := filepath.Join(dir, "book.xlsx")
		x := excelize.NewFile()
		x.SetCellValue("Sheet1", "A1", 42)
		if err := x.SaveAs(p); err != nil {
			return err
		}
		y, err := excelize.OpenFile(p)
		if err != nil {
			return err
		}
		defer y.Close()
		v, err := y.GetCellValue("Sheet1", "A1")
		return want(v == "42", "%q %v", v, err)
	}},
	{"goja", func() error {
		v, err := goja.New().RunString("[1,2,3].map(x => x * 2).join()")
		return want(err == nil && v.String() == "2,4,6", "%v %v", v, err)
	}},
	{"wazero", func() error {
		ctx := context.Background()
		r := wazero.NewRuntime(ctx)
		defer r.Close(ctx)
		// (func (export "add") (param i32 i32) (result i32) local.get 0 local.get 1 i32.add)
		m, err := r.Instantiate(ctx, []byte("\x00asm\x01\x00\x00\x00\x01\x07\x01\x60\x02\x7f\x7f\x01\x7f\x03\x02\x01\x00\x07\x07\x01\x03add\x00\x00\x0a\x09\x01\x07\x00\x20\x00\x20\x01\x6a\x0b"))
		if err != nil {
			return err
		}
		v, err := m.ExportedFunction("add").Call(ctx, 2, 3)
		return want(err == nil && v[0] == 5, "%v %v", v, err)
	}},
}

type quiet struct{}

func (quiet) Infof(string, ...any)      {}
func (quiet) Errorf(string, ...any)     {}
func (quiet) Fatalf(f string, a ...any) { panic(fmt.Sprintf(f, a...)) }

func main() {
	dir = filepath.Join(os.Args[1], "modrun")
	os.RemoveAll(dir)
	os.MkdirAll(dir, 0o755)
	fmt.Println(runtime.GOOS, runtime.GOARCH, dir)
	// BIOS (386): IDE disk I/O by ports, badger takes minutes
	limit := 60 * time.Second
	if runtime.GOARCH == "386" {
		limit = 5 * time.Minute
	}
	failed := 0
	for _, t := range tests {
		if len(os.Args) > 2 && !slices.ContainsFunc(os.Args[2:], func(s string) bool { return strings.HasPrefix(t.name, s) }) {
			continue
		}
		start := time.Now()
		dog := time.AfterFunc(limit, func() {
			b := make([]byte, 1<<20)
			fmt.Printf("STUCK %s\n%s\n", t.name, b[:runtime.Stack(b, true)])
			os.Exit(9)
		})
		err := func() (err error) {
			defer func() {
				if r := recover(); r != nil {
					err = fmt.Errorf("panic: %v\n%s", r, debug.Stack())
				}
			}()
			return t.f()
		}()
		dog.Stop()
		if err != nil {
			failed++
			fmt.Printf("FAIL %s: %v\n", t.name, err)
		} else {
			fmt.Printf("ok   %s (%d ms)\n", t.name, time.Since(start).Milliseconds())
		}
	}
	os.RemoveAll(dir)
	fmt.Println("failed:", failed)
}
