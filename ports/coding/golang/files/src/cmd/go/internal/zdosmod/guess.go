// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package zdosmod

import (
	"bytes"
	"go/ast"
	"go/build/constraint"
	"go/parser"
	"go/token"
	"go/types"
	"os"
	"path"
	"path/filepath"
	"strings"

	"cmd/go/internal/cfg"
)

// guess finds the packages of a module without rules that need to see
// ZDOS as Linux: what is built for ZDOS uses something that only files
// for Linux have, or nothing is built at all. They get "as linux" rules.
func guess(root string) (list []rule) {
	var maybe []*folder // Linux has exported names there that ZDOS doesn't
	filepath.WalkDir(root, func(p string, e os.DirEntry, err error) error {
		if err != nil || !e.IsDir() {
			return nil
		}
		if n := e.Name(); p != root && (n == "testdata" || n == "vendor" || strings.HasPrefix(n, ".") || strings.HasPrefix(n, "_")) {
			return filepath.SkipDir
		}
		rel, err := filepath.Rel(root, p)
		if err != nil {
			return nil
		}
		f := &folder{dir: filepath.ToSlash(rel)}
		if f.needsLinux(p) {
			list = append(list, asLinux(f.dir))
		} else if len(f.missing) > 0 {
			maybe = append(maybe, f)
		}
		return nil
	})
	if len(maybe) == 0 {
		return list
	}
	// Does another package of the module use such a name?
	filepath.WalkDir(root, func(p string, e os.DirEntry, err error) error {
		if err != nil || e.IsDir() || !strings.HasSuffix(p, ".go") || strings.HasSuffix(p, "_test.go") {
			return nil
		}
		b, err := os.ReadFile(p)
		if err != nil || !built(e.Name(), b, "zdos") && !built(e.Name(), b, "linux") {
			return nil
		}
		for i, f := range maybe {
			if f == nil || !bytes.Contains(b, []byte(path.Base(f.dir)+"\"")) {
				continue
			}
			for n := range f.missing {
				if bytes.Contains(b, []byte(path.Base(f.dir)+"."+n)) {
					list = append(list, asLinux(f.dir))
					maybe[i] = nil
					break
				}
			}
		}
		return nil
	})
	return list
}

func asLinux(dir string) rule { return rule{verb: "as", args: []string{"linux"}, dir: dir} }

type folder struct {
	dir     string
	missing map[string]bool
}

func (f *folder) needsLinux(dir string) bool {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return false
	}
	var here, linux []string // for ZDOS; for Linux only
	src := map[string][]byte{}
	for _, e := range entries {
		n := e.Name()
		if !strings.HasSuffix(n, ".go") || strings.HasSuffix(n, "_test.go") || n[0] == '_' || n[0] == '.' {
			continue
		}
		b, err := os.ReadFile(filepath.Join(dir, n))
		if err != nil {
			return false
		}
		src[n] = b
		z, l := built(n, b, "zdos"), built(n, b, "linux")
		if z {
			here = append(here, n)
		} else if l {
			linux = append(linux, n)
		}
	}
	if len(linux) == 0 {
		return false
	}
	if len(here) == 0 {
		return true
	}
	fset := token.NewFileSet()
	parse := func(names []string) (files []*ast.File) {
		for _, n := range names {
			if f, err := parser.ParseFile(fset, n, src[n], parser.SkipObjectResolution); err == nil {
				files = append(files, f)
			}
		}
		return files
	}
	mine, theirs := parse(here), parse(linux)
	have, haveMember := declared(mine)
	new, newMember := declared(theirs)
	for n := range have {
		delete(new, n)
	}
	for n := range haveMember {
		delete(newMember, n)
	}
	for _, g := range mine {
		if uses(g, new, newMember) {
			return true
		}
	}
	for n := range new {
		if token.IsExported(n) {
			if f.missing == nil {
				f.missing = map[string]bool{}
			}
			f.missing[n] = true
		}
	}
	return false
}

// built tells whether the file is in a build without cgo for the system.
func built(name string, b []byte, osName string) bool {
	stem := strings.TrimSuffix(name, ".go")
	parts := strings.Split(stem, "_")
	if n := len(parts); n > 1 {
		last := parts[n-1]
		if arches[last] {
			if last != cfg.Goarch {
				return false
			}
			if n > 2 {
				last = parts[n-2]
			}
		}
		if systems[last] && last != osName {
			return false
		}
	}
	ok := true
	constrain(b, func(x constraint.Expr) constraint.Expr {
		ok = x.Eval(func(tag string) bool {
			return tag == osName || tag == cfg.Goarch || tag == "gc" || tag == "unix" && osName == "linux" ||
				strings.HasPrefix(tag, "go1.")
		})
		return x
	})
	return ok && !bytes.Contains(b, []byte("\nimport \"C\"\n"))
}

func set(s string) map[string]bool {
	m := map[string]bool{}
	for _, w := range strings.Fields(s) {
		m[w] = true
	}
	return m
}

var (
	systems = set("aix android darwin dragonfly freebsd hurd illumos ios js linux nacl netbsd openbsd plan9 solaris wasip1 windows zdos zos")
	arches  = set("386 amd64 arm arm64 loong64 mips mips64 mips64le mipsle ppc64 ppc64le riscv64 s390x sparc64 wasm")
)

// declared gives the files' top-level names, and their methods and fields.
func declared(files []*ast.File) (names, members map[string]bool) {
	names, members = map[string]bool{}, map[string]bool{}
	for _, f := range files {
		for _, d := range f.Decls {
			switch d := d.(type) {
			case *ast.FuncDecl:
				if d.Recv != nil {
					members[d.Name.Name] = true
				} else if d.Name.Name != "init" && d.Name.Name != "main" {
					names[d.Name.Name] = true
				}
			case *ast.GenDecl:
				for _, s := range d.Specs {
					switch s := s.(type) {
					case *ast.ValueSpec:
						for _, n := range s.Names {
							names[n.Name] = true
						}
					case *ast.TypeSpec:
						names[s.Name.Name] = true
						ast.Inspect(s.Type, func(n ast.Node) bool {
							if f, ok := n.(*ast.Field); ok {
								for _, n := range f.Names {
									members[n.Name] = true
								}
							}
							return true
						})
					}
				}
			}
		}
	}
	delete(names, "_")
	return names, members
}

// uses tells whether the file uses one of the names, or x.member with one
// of the members where x isn't a package.
func uses(f *ast.File, names, members map[string]bool) bool {
	imports := map[string]bool{}
	for _, i := range f.Imports {
		p := strings.Trim(i.Path.Value, "\"`")
		imports[path.Base(p)] = true
		if i.Name != nil {
			imports[i.Name.Name] = true
		}
	}
	found := false
	skip := map[*ast.Ident]bool{} // not uses
	ast.Inspect(f, func(n ast.Node) bool {
		if found {
			return false
		}
		switch n := n.(type) {
		case *ast.SelectorExpr:
			skip[n.Sel] = true
			if x, ok := n.X.(*ast.Ident); ok && imports[x.Name] {
				return false
			}
			found = members[n.Sel.Name]
		case *ast.KeyValueExpr:
			if k, ok := n.Key.(*ast.Ident); ok {
				skip[k] = true
			}
		case *ast.Field:
			for _, i := range n.Names {
				skip[i] = true
			}
		case *ast.FuncDecl:
			skip[n.Name] = true
		case *ast.Ident:
			found = !skip[n] && names[n.Name] && types.Universe.Lookup(n.Name) == nil
		}
		return !found
	})
	return found
}
