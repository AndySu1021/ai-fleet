package main

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"go/ast"
	"go/parser"
	"go/printer"
	"go/token"
	"strings"
)

// 這次新增的函式、方法與型別。改簽名、搬到別的檔案都不算新增。
func newDecls(repo, base string) ([]string, error) {
	raw, err := git(repo, "diff", "--name-status", "--no-renames", "-z", base, "HEAD", "--", "*.go")
	if err != nil {
		return nil, err
	}
	old := map[string]bool{}
	type decl struct{ file, name string }
	var cur []decl
	f := strings.Split(raw, "\x00")
	for i := 0; i+1 < len(f); i += 2 {
		status, file := f[i], f[i+1]
		if strings.HasSuffix(file, "_test.go") || strings.HasPrefix(file, "vendor/") || strings.Contains(file, "/vendor/") || strings.HasPrefix(file, ".fleet/") {
			continue
		}
		if status != "A" {
			names, err := decls(repo, base+":"+file)
			if err != nil {
				return nil, err
			}
			for _, n := range names {
				old[n] = true
			}
		}
		if status != "D" {
			names, err := decls(repo, "HEAD:"+file)
			if err != nil {
				return nil, err
			}
			for _, n := range names {
				cur = append(cur, decl{file, n})
			}
		}
	}
	var out []string
	for _, d := range cur {
		if !old[d.name] {
			short := d.name[strings.LastIndex(d.name, ".")+1:]
			out = append(out, d.file+"\t"+short)
		}
	}
	return uniq(out), nil
}

// 方法以「接收者.名稱」表示，不同型別的同名方法才不會互相遮蔽
func decls(repo, rev string) ([]string, error) {
	src, err := git(repo, "show", rev)
	if err != nil {
		return nil, err
	}
	file, err := parser.ParseFile(token.NewFileSet(), rev, src, parser.ParseComments)
	if err != nil {
		return nil, fmt.Errorf("無法解析 %w", err)
	}
	if ast.IsGenerated(file) {
		return nil, nil
	}
	var out []string
	for _, d := range file.Decls {
		switch d := d.(type) {
		case *ast.FuncDecl:
			if d.Recv != nil && len(d.Recv.List) > 0 {
				out = append(out, receiver(d.Recv.List[0].Type)+"."+d.Name.Name)
			} else if d.Name.Name != "main" && d.Name.Name != "init" {
				out = append(out, d.Name.Name)
			}
		case *ast.GenDecl:
			for _, s := range d.Specs {
				if t, ok := s.(*ast.TypeSpec); ok {
					out = append(out, t.Name.Name)
				}
			}
		}
	}
	return out, nil
}

func receiver(e ast.Expr) string {
	switch e := e.(type) {
	case *ast.StarExpr:
		return receiver(e.X)
	case *ast.IndexExpr:
		return receiver(e.X)
	case *ast.IndexListExpr:
		return receiver(e.X)
	case *ast.Ident:
		return e.Name
	}
	return "?"
}

// 測試函式內容的雜湊，忽略排版。找不到或有多個同名時回報錯誤。
func testBody(repo, name string) ([]string, error) {
	files, err := git(repo, "grep", "-lz", "func "+name+"(", "HEAD", "--", "*_test.go")
	if err != nil {
		return nil, fmt.Errorf("找不到測試 %s", name)
	}
	var out []string
	for _, rev := range strings.Split(files, "\x00") {
		if rev == "" {
			continue
		}
		src, err := git(repo, "show", rev)
		if err != nil {
			return nil, err
		}
		fset := token.NewFileSet()
		file, err := parser.ParseFile(fset, rev, src, 0)
		if err != nil {
			return nil, err
		}
		for _, d := range file.Decls {
			if fn, ok := d.(*ast.FuncDecl); ok && fn.Recv == nil && fn.Name.Name == name {
				var b bytes.Buffer
				if err := printer.Fprint(&b, fset, fn); err != nil {
					return nil, err
				}
				out = append(out, fmt.Sprintf("%x", sha256.Sum256(b.Bytes())))
			}
		}
	}
	if len(out) != 1 {
		return nil, fmt.Errorf("測試 %s 應該剛好有一個，找到 %d 個", name, len(out))
	}
	return out, nil
}
