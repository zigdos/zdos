// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos

package fsnotify

import (
	"os"
	"path/filepath"
	"sync"
	"syscall"
	"time"
)

// ZDOS counts the changes to all files (syscall.FileChanges): after each
// one what is watched is read again and compared. A renamed file is one
// removed and one created.
type zdos struct {
	Events chan Event
	Errors chan error

	mu      sync.Mutex
	watches map[string]*watched
	done    chan struct{}
	ended   chan struct{}
	start   sync.Once
}

type watched struct {
	dir   bool
	files map[string]entry // by name; a file's own is ""
}

type entry struct {
	size int64
	time time.Time
	mode os.FileMode
}

// Watcher, as in this version
type Watcher struct {
	Events chan Event
	Errors chan error
	b      *zdos
}

func NewWatcher() (*Watcher, error) { return NewBufferedWatcher(0) }

func NewBufferedWatcher(sz uint) (*Watcher, error) {
	w := &Watcher{Events: make(chan Event, sz), Errors: make(chan error)}
	w.b = &zdos{Events: w.Events, Errors: w.Errors, watches: map[string]*watched{}, done: make(chan struct{}), ended: make(chan struct{})}
	return w, nil
}

func (w *Watcher) Add(name string) error                     { return w.b.Add(name) }
func (w *Watcher) Remove(name string) error                  { return w.b.Remove(name) }
func (w *Watcher) WatchList() []string                       { return w.b.WatchList() }
func (w *Watcher) Close() error                              { return w.b.Close() }
func (w *Watcher) AddWith(name string, opts ...addOpt) error { return w.b.Add(name) }

func entryOf(i os.FileInfo) entry {
	if i.IsDir() {
		return entry{mode: i.Mode()} // its size and time change with its files
	}
	return entry{i.Size(), i.ModTime(), i.Mode()}
}

func look(name string) (*watched, error) {
	i, err := os.Stat(name)
	if err != nil {
		return nil, err
	}
	w := &watched{dir: i.IsDir(), files: map[string]entry{}}
	if !w.dir {
		w.files[""] = entryOf(i)
		return w, nil
	}
	list, err := os.ReadDir(name)
	for _, d := range list {
		if i, err := d.Info(); err == nil {
			w.files[d.Name()] = entryOf(i)
		}
	}
	return w, err
}

func (w *zdos) isClosed() bool {
	select {
	case <-w.done:
		return true
	default:
		return false
	}
}

func (w *zdos) Add(name string) error { return w.AddWith(name) }

func (w *zdos) AddWith(name string, opts ...addOpt) error {
	if w.isClosed() {
		return ErrClosed
	}
	name = filepath.Clean(name)
	now := syscall.FileChanges(0, 0)
	x, err := look(name)
	if err != nil {
		return err
	}
	w.mu.Lock()
	if w.watches[name] == nil {
		w.watches[name] = x
	}
	w.mu.Unlock()
	w.start.Do(func() { go w.run(now) })
	return nil
}

func (w *zdos) Remove(name string) error {
	if w.isClosed() {
		return nil
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	name = filepath.Clean(name)
	if w.watches[name] == nil {
		return ErrNonExistentWatch
	}
	delete(w.watches, name)
	return nil
}

func (w *zdos) WatchList() []string {
	if w.isClosed() {
		return nil
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	list := make([]string, 0, len(w.watches))
	for n := range w.watches {
		list = append(list, n)
	}
	return list
}

func (w *zdos) Close() error {
	w.mu.Lock()
	if w.isClosed() {
		w.mu.Unlock()
		return nil
	}
	close(w.done)
	w.mu.Unlock()
	w.start.Do(func() { w.end() })
	<-w.ended
	return nil
}

func (w *zdos) end() {
	close(w.Events)
	close(w.Errors)
	close(w.ended)
}

func (w *zdos) run(last uint32) {
	defer w.end()
	for !w.isClosed() {
		now := syscall.FileChanges(last, 250)
		if now == last {
			continue
		}
		last = now
		w.mu.Lock()
		names := make([]string, 0, len(w.watches))
		for n := range w.watches {
			names = append(names, n)
		}
		w.mu.Unlock()
		for _, n := range names {
			w.compare(n)
		}
	}
}

func (w *zdos) send(dir, name string, op Op) {
	if name != "" {
		dir = filepath.Join(dir, name)
	}
	select {
	case w.Events <- Event{Name: dir, Op: op}:
	case <-w.done:
	}
}

func (w *zdos) compare(name string) {
	now, err := look(name)
	w.mu.Lock()
	old := w.watches[name]
	if old == nil {
		w.mu.Unlock()
		return
	}
	if err != nil {
		delete(w.watches, name)
		w.mu.Unlock()
		w.send(name, "", Remove)
		return
	}
	w.watches[name] = now
	w.mu.Unlock()
	for f := range old.files {
		if _, ok := now.files[f]; !ok {
			w.send(name, f, Remove)
		}
	}
	for f, e := range now.files {
		was, ok := old.files[f]
		switch {
		case !ok:
			w.send(name, f, Create)
			if e.size > 0 {
				w.send(name, f, Write)
			}
		case e.size != was.size || !e.time.Equal(was.time):
			w.send(name, f, Write)
		case e.mode != was.mode:
			w.send(name, f, Chmod)
		case e.mode.IsRegular() && time.Since(e.time) < 2*time.Second:
			// Times are whole seconds: written again in the same one
			w.send(name, f, Write)
		}
	}
}
