// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package user

import (
	"os"
	"strconv"
	"strings"
)

// ZDOS's users are in USERS.CFG (name:uid:x:shell), their groups in
// GROUPS.CFG (name:gid:members), in C:\CONF; names have no case.
// Without the files there is ROOT, user 0 of group 0.

func fields(file string, f func(v []string) bool) {
	b, _ := os.ReadFile(`C:\CONF\` + file)
	for line := range strings.SplitSeq(string(b), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || line[0] == '#' {
			continue
		}
		if v := strings.Split(line, ":"); len(v) >= 2 && f(v) {
			return
		}
	}
}

func userOf(name, uid string) *User {
	home := `C:\USERS\` + strings.ToUpper(name)
	gid := uid
	if uid == currentUID() {
		gid = currentGID()
		if h := os.Getenv("HOME"); h != "" {
			home = h
		}
	}
	return &User{Uid: uid, Gid: gid, Username: name, Name: name, HomeDir: home}
}

func lookupUser(name string) (*User, error) {
	var u *User
	fields("USERS.CFG", func(v []string) bool {
		if strings.EqualFold(v[0], name) {
			u = userOf(v[0], v[1])
		}
		return u != nil
	})
	if u == nil && strings.EqualFold(name, "ROOT") {
		u = userOf("ROOT", "0")
	}
	if u == nil {
		return nil, UnknownUserError(name)
	}
	return u, nil
}

func lookupUserId(uid string) (*User, error) {
	i, err := strconv.Atoi(uid)
	if err != nil {
		return nil, err
	}
	var u *User
	fields("USERS.CFG", func(v []string) bool {
		if v[1] == uid {
			u = userOf(v[0], uid)
		}
		return u != nil
	})
	if u == nil && i == 0 {
		u = userOf("ROOT", "0")
	}
	if u == nil {
		return nil, UnknownUserIdError(i)
	}
	return u, nil
}

func groupBy(match func(name, gid string) bool) *Group {
	var g *Group
	fields("GROUPS.CFG", func(v []string) bool {
		if match(v[0], v[1]) {
			g = &Group{Name: v[0], Gid: v[1]}
		}
		return g != nil
	})
	if g == nil && match("ROOT", "0") {
		g = &Group{Name: "ROOT", Gid: "0"}
	}
	return g
}

func lookupGroup(name string) (*Group, error) {
	if g := groupBy(func(n, _ string) bool { return strings.EqualFold(n, name) }); g != nil {
		return g, nil
	}
	return nil, UnknownGroupError(name)
}

func lookupGroupId(gid string) (*Group, error) {
	if g := groupBy(func(_, id string) bool { return id == gid }); g != nil {
		return g, nil
	}
	return nil, UnknownGroupIdError(gid)
}

func listGroups(u *User) ([]string, error) {
	ids := []string{u.Gid}
	fields("GROUPS.CFG", func(v []string) bool {
		if len(v) >= 3 && v[1] != u.Gid {
			for m := range strings.SplitSeq(v[2], ",") {
				if strings.EqualFold(strings.TrimSpace(m), u.Username) {
					ids = append(ids, v[1])
					break
				}
			}
		}
		return false
	})
	return ids, nil
}
