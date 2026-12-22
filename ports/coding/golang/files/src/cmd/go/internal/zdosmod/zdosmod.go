// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

// Package zdosmod makes modules that don't know ZDOS build for it.
//
// GOROOT/lib/zdosmod/MODULE/PATH has files to add to the module, in its
// folders, and RULES, a line each, # comments:
//
//	as OS [PATTERN...]    the files (all) see ZDOS as OS too: in their
//	                      build constraints and names (x_OS.go)
//	drop PATTERN...       without these files
//	without TAG           this build tag isn't set (amd64: no assembly)
//	edit FILE "A" "B"     B in place of A in the file, if it is there
//
// Modules without RULES get "as linux" for their packages that need it
// (guess.go).
//
// A PATTERN is a file's path in the module, where * is any text. A module
// path's /v2 and the like may be left out of MODULE/PATH. Versions before
// v1.2.3 have rules of their own in MODULE/PATH/before-v1.2.3. The build sees a
// patched copy, in GOMODCACHE/cache/zdos; the download stays as it is.
package zdosmod

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"go/build/constraint"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"

	"cmd/go/internal/base"
	"cmd/go/internal/cfg"
	"cmd/go/internal/fsys"

	"golang.org/x/mod/module"
	"golang.org/x/mod/semver"
)

// Init starts patching; for GOOS=zdos, once GOMODCACHE is known.
func Init() {
	if cfg.Goos == "zdos" && cfg.GOMODCACHE != "" && os.Getenv("GOZDOSMOD") != "off" {
		fsys.ModDir = modDir
	}
}

var roots sync.Map // a module's folder -> its patched copy, "" for none

// modDir gives the module folder that file is in and the one to take in
// its place; "" if it isn't of a module to patch.
func modDir(file string) (from, to string) {
	root, mod, vers := moduleOf(file)
	if root == "" {
		return "", ""
	}
	if v, ok := roots.Load(root); ok {
		return root, v.(string)
	}
	to, err := patched(root, mod, rulesOf(mod, vers))
	if err != nil {
		base.Fatalf("go: patching %s for ZDOS: %v", mod, err)
	}
	if _, err := os.Stat(root); err == nil {
		roots.Store(root, to) // not before it is downloaded
	}
	return root, to
}

// moduleOf finds the module of a file in GOMODCACHE (path@version) or in
// a vendor folder.
func moduleOf(file string) (root, mod, vers string) {
	sep := string(filepath.Separator)
	if rest, ok := strings.CutPrefix(file, cfg.GOMODCACHE+sep); ok {
		at := strings.IndexByte(rest, '@')
		if at < 0 || strings.HasPrefix(rest, "cache"+sep) {
			return "", "", ""
		}
		end := strings.IndexByte(rest[at:], filepath.Separator)
		if end < 0 {
			end = len(rest) - at
		}
		mod, err := module.UnescapePath(filepath.ToSlash(rest[:at]))
		if err != nil {
			return "", "", ""
		}
		return file[:len(file)-len(rest)+at+end], mod, rest[at+1 : at+end]
	}
	i := strings.LastIndex(file, sep+"vendor"+sep)
	if i < 0 || strings.HasPrefix(file, cfg.GOROOT+sep) {
		return "", "", ""
	}
	i += len(sep + "vendor" + sep)
	mods := vendored(file[:i])
	for p := filepath.ToSlash(file[i:]); p != "."; p = path.Dir(p) {
		if v, ok := mods[p]; ok {
			return file[:i] + filepath.FromSlash(p), p, v
		}
	}
	return "", "", ""
}

var vendors sync.Map // a vendor folder -> its modules' versions

func vendored(dir string) map[string]string {
	if m, ok := vendors.Load(dir); ok {
		return m.(map[string]string)
	}
	m := map[string]string{}
	b, _ := os.ReadFile(filepath.Join(dir, "modules.txt"))
	for line := range strings.Lines(string(b)) {
		if f := strings.Fields(line); len(f) >= 3 && f[0] == "#" {
			m[f[1]] = f[2]
		}
	}
	vendors.Store(dir, m)
	return m
}

var version = regexp.MustCompile(`^v[0-9]+$`)

// rulesOf gives the folder with the module's rules, or "".
func rulesOf(mod, vers string) string {
	dir := filepath.Join(cfg.GOROOT, "lib", "zdosmod", filepath.FromSlash(mod))
	if _, err := os.Stat(filepath.Join(dir, "RULES")); err == nil {
		// Folders for older versions: before-v1.7.0
		old, _ := filepath.Glob(filepath.Join(dir, "before-*"))
		best := ""
		for _, o := range old {
			v := strings.TrimPrefix(filepath.Base(o), "before-")
			if semver.Compare(vers, v) < 0 && (best == "" || semver.Compare(v, best) < 0) {
				best = v
			}
		}
		if best != "" {
			return filepath.Join(dir, "before-"+best)
		}
		return dir
	}
	if version.MatchString(path.Base(mod)) {
		return rulesOf(path.Dir(mod), vers)
	}
	return ""
}

type rule struct {
	verb string
	args []string
	dir  string // only this folder's files
}

func readRules(file string) (list []rule, err error) {
	b, err := os.ReadFile(file)
	if err != nil {
		return nil, err
	}
	for n, line := range strings.Split(string(b), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || line[0] == '#' {
			continue
		}
		var f []string
		for line != "" {
			if line[0] == '"' {
				q, err := strconv.QuotedPrefix(line)
				if err != nil {
					return nil, fmt.Errorf("%s:%d: %v", file, n+1, err)
				}
				s, _ := strconv.Unquote(q)
				f, line = append(f, s), strings.TrimSpace(line[len(q):])
				continue
			}
			word, rest, _ := strings.Cut(line, " ")
			f, line = append(f, word), strings.TrimSpace(rest)
		}
		r := rule{verb: f[0], args: f[1:]}
		if ok := r.verb == "as" && len(f) > 1 || r.verb == "drop" && len(f) > 1 || r.verb == "without" && len(f) == 2 || r.verb == "edit" && len(f) == 4; !ok {
			return nil, fmt.Errorf("%s:%d: not a rule", file, n+1)
		}
		list = append(list, r)
	}
	return list, nil
}

func matches(patterns []string, name string) bool {
	for _, p := range patterns {
		if p == name || strings.Contains(p, "*") &&
			regexp.MustCompile("^"+strings.ReplaceAll(regexp.QuoteMeta(p), `\*`, ".*")+"$").MatchString(name) {
			return true
		}
	}
	return false
}

// patched makes the module's patched copy, unless it is there.
func patched(root, mod, rules string) (string, error) {
	if _, err := os.Stat(root); err != nil {
		return "", nil // not downloaded yet
	}
	// One for each version, and each state of the rules and (in vendor)
	// of the module
	h := sha256.New()
	fmt.Fprintln(h, "4", root, cfg.Goarch)
	var dirs []string
	if rules != "" {
		dirs = append(dirs, rules)
	}
	if !strings.HasPrefix(root, cfg.GOMODCACHE) {
		dirs = append(dirs, root)
	}
	for _, d := range dirs {
		err := filepath.WalkDir(d, func(p string, e fs.DirEntry, err error) error {
			if err != nil || e.IsDir() {
				return err
			}
			st, err := e.Info()
			if err == nil {
				fmt.Fprintln(h, p, st.Size(), st.ModTime().Unix())
			}
			return err
		})
		if err != nil {
			return "", err
		}
	}
	name := path.Base(mod) + "-" + hex.EncodeToString(h.Sum(nil)[:8])
	if version.MatchString(path.Base(mod)) {
		name = path.Base(path.Dir(mod)) + "-" + name
	}
	dir := filepath.Join(cfg.GOMODCACHE, "cache", "zdos", name)
	if _, err := os.Stat(dir); err == nil {
		return dir, nil
	}
	if _, err := os.Stat(dir + ".none"); err == nil {
		return "", nil // looked at before: it is fine as it is
	}
	if err := os.MkdirAll(filepath.Dir(dir), 0o777); err != nil {
		return "", err
	}
	var list []rule
	var err error
	if rules != "" {
		if list, err = readRules(filepath.Join(rules, "RULES")); err != nil {
			return "", err
		}
	} else if list = guess(root); len(list) == 0 {
		return "", os.WriteFile(dir+".none", nil, 0o666)
	}
	tmp, err := os.MkdirTemp(filepath.Dir(dir), "new")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(tmp)
	if err := copyTree(tmp, root, func(name string, b []byte) (string, []byte, error) { return apply(list, name, b) }); err != nil {
		return "", err
	}
	if rules == "" {
		err = os.Rename(tmp, dir)
		if _, e := os.Stat(dir); e == nil {
			err = nil
		}
		return dir, err
	}
	if err := copyTree(tmp, rules, func(name string, b []byte) (string, []byte, error) {
		if name == "RULES" {
			name = ""
		}
		return name, b, nil
	}); err != nil {
		return "", err
	}
	if err := os.Rename(tmp, dir); err != nil {
		if _, e := os.Stat(dir); e == nil {
			return dir, nil // another go command was faster
		}
		return "", err
	}
	return dir, nil
}

// copyTree copies what change makes of from's files (name "": none).
func copyTree(to, from string, change func(name string, b []byte) (string, []byte, error)) error {
	return filepath.WalkDir(from, func(p string, e fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(from, p)
		if err != nil {
			return err
		}
		if e.IsDir() {
			if strings.HasPrefix(e.Name(), "before-v") && from != p {
				return filepath.SkipDir // rules for older versions
			}
			return os.MkdirAll(filepath.Join(to, rel), 0o777)
		}
		if !e.Type().IsRegular() {
			return nil
		}
		b, err := os.ReadFile(p)
		if err != nil {
			return err
		}
		name, b, err := change(filepath.ToSlash(rel), b)
		if err != nil || name == "" {
			return err
		}
		return os.WriteFile(filepath.Join(to, filepath.FromSlash(name)), b, 0o666)
	})
}

func apply(list []rule, name string, b []byte) (string, []byte, error) {
	out := name
	for _, r := range list {
		if r.dir != "" && r.dir != path.Dir(name) {
			continue
		}
		switch r.verb {
		case "drop":
			if matches(r.args, name) {
				return "", nil, nil
			}
		case "edit":
			if matches(r.args[:1], name) {
				b = []byte(strings.ReplaceAll(string(b), r.args[1], r.args[2]))
			}
		case "without":
			if strings.Contains(path.Base(name), "_"+r.args[0]+".") {
				return "", nil, nil
			}
			if ext := path.Ext(name); ext == ".go" || ext == ".s" {
				b = constrain(b, func(x constraint.Expr) constraint.Expr { return without(x, r.args[0]) })
			}
		case "as":
			if (len(r.args) == 1 || matches(r.args[1:], name)) && !strings.HasSuffix(name, "_test.go") {
				out, b = seenAs(r.args[0], out, b)
			}
		}
	}
	return out, b, nil
}

// seenAs makes a file of os one of ZDOS too.
func seenAs(osName, name string, b []byte) (string, []byte) {
	ext := path.Ext(name)
	if ext != ".go" && ext != ".s" {
		return name, b
	}
	stem := strings.TrimSuffix(name, ext)
	if arch := "_" + cfg.Goarch; strings.HasSuffix(stem, "_"+osName) {
		stem += "_zdos" // x_linux_zdos.go: only the last counts
	} else if s, ok := strings.CutSuffix(stem, "_"+osName+arch); ok {
		stem = s + "_" + osName + "_zdos" + arch
	}
	return stem + ext, constrain(b, func(x constraint.Expr) constraint.Expr { return with(x, osName) })
}

// constrain changes a file's build constraint; // +build lines become a
// //go:build one.
func constrain(b []byte, change func(constraint.Expr) constraint.Expr) []byte {
	lines := strings.SplitAfter(string(b), "\n")
	var old constraint.Expr
	first := -1
	for i, line := range lines {
		t := strings.TrimSpace(line)
		if strings.HasPrefix(t, "package ") {
			break
		}
		isGo := constraint.IsGoBuild(t)
		if !isGo && !constraint.IsPlusBuild(t) {
			continue
		}
		x, err := constraint.Parse(t)
		if err != nil {
			return b
		}
		if isGo {
			lines[i] = "//go:build " + change(x).String() + "\n"
			return []byte(strings.Join(lines, ""))
		}
		if old == nil {
			old, first = x, i
		} else {
			old = &constraint.AndExpr{X: old, Y: x}
			lines[i] = "\n"
		}
	}
	if old != nil {
		lines[first] = "//go:build " + change(old).String() + "\n\n"
	}
	return []byte(strings.Join(lines, ""))
}

// without makes the tag one that is never set.
func without(x constraint.Expr, tag string) constraint.Expr {
	switch x := x.(type) {
	case *constraint.TagExpr:
		if x.Tag == tag {
			return &constraint.TagExpr{Tag: "never"}
		}
	case *constraint.NotExpr:
		return &constraint.NotExpr{X: without(x.X, tag)}
	case *constraint.AndExpr:
		return &constraint.AndExpr{X: without(x.X, tag), Y: without(x.Y, tag)}
	case *constraint.OrExpr:
		return &constraint.OrExpr{X: without(x.X, tag), Y: without(x.Y, tag)}
	}
	return x
}

func with(x constraint.Expr, osName string) constraint.Expr {
	switch x := x.(type) {
	case *constraint.TagExpr:
		// unix: the systems that are ones
		if x.Tag == osName || x.Tag == "unix" && osName != "windows" && osName != "plan9" && osName != "js" && osName != "wasip1" {
			return &constraint.OrExpr{X: x, Y: &constraint.TagExpr{Tag: "zdos"}}
		}
	case *constraint.NotExpr:
		return &constraint.NotExpr{X: with(x.X, osName)}
	case *constraint.AndExpr:
		return &constraint.AndExpr{X: with(x.X, osName), Y: with(x.Y, osName)}
	case *constraint.OrExpr:
		return &constraint.OrExpr{X: with(x.X, osName), Y: with(x.Y, osName)}
	}
	return x
}
