// fleetcheck 是 fleetctl 使用的檢查工具，只依賴標準庫。
//
//	fleetcheck compat  找出會弄壞舊版 app、舊版 web，或同時在線上的舊版後端的改動
//	fleetcheck auth    找出沒有標示需要登入的新 API
//	fleetcheck decls   列出這次新增的函式與型別
//	fleetcheck body    輸出某個測試函式內容的雜湊，用來確認測試沒有被改過
//
// 每個問題輸出一行「F<TAB>ID」，提醒輸出「N<TAB>文字」，全部完成後輸出「OK」。
// 呼叫端必須看到 OK 才算檢查成功，避免中途失敗被當成沒有問題。
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"os/exec"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "用法：fleetcheck compat|auth|decls|body")
		os.Exit(2)
	}
	fs := flag.NewFlagSet(os.Args[1], flag.ExitOnError)
	repo := fs.String("repo", ".", "專案根目錄")
	base := fs.String("base", "", "比較的基準 commit")
	spec := fs.String("spec", "", "API 定義檔，一行一個，可用 * 與 **")
	gen := fs.String("gen", "", "重新產生 API 定義檔的指令")
	name := fs.String("name", "", "測試函式名稱")
	fs.Parse(os.Args[2:])

	var found, notes []string
	var err error
	switch os.Args[1] {
	case "compat":
		found, notes, err = runCompat(*repo, *base, *spec, *gen)
	case "auth":
		found, notes, err = checkSpec(*repo, *base, *spec, unprotected)
	case "decls":
		found, err = newDecls(*repo, *base)
	case "body":
		found, err = testBody(*repo, *name)
	default:
		err = errors.New("不認得的檢查：" + os.Args[1])
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "檢查無法完成：", err)
		os.Exit(2)
	}
	for _, f := range found {
		fmt.Println("F\t" + f)
	}
	for _, n := range notes {
		fmt.Println("N\t" + n)
	}
	fmt.Println("OK")
}

func runCompat(repo, base, spec, gen string) (found, notes []string, err error) {
	if spec != "" && gen != "" {
		cmd := exec.Command("sh", "-c", gen)
		cmd.Dir = repo
		if out, err := cmd.CombinedOutput(); err != nil {
			return nil, nil, fmt.Errorf("產生 API 定義失敗：%w\n%s", err, out)
		}
		if out, err := git(repo, append([]string{"status", "--porcelain", "--untracked-files=all", "--"}, globs(spec)...)...); err != nil {
			return nil, nil, err
		} else if out != "" {
			return nil, nil, fmt.Errorf("API 定義檔和程式碼不一致，已重新產生，請檢查後 commit：\n%s", out)
		}
	}
	found, notes, err = checkSpec(repo, base, spec, compareSpecs)
	if err != nil {
		return nil, nil, err
	}
	changed, err := git(repo, "diff", "--name-status", "--no-renames", "-z", base, "HEAD", "--", "*.sql")
	if err != nil {
		return nil, nil, err
	}
	f := strings.Split(changed, "\x00")
	for i := 0; i+1 < len(f); i += 2 {
		status, file := f[i], f[i+1]
		// 測試資料不會在正式環境執行
		if testFile.MatchString(file) && !strings.Contains(strings.ToLower(file), "migrat") {
			continue
		}
		if status != "A" {
			// 已經合併的 migration 可能已在某些環境執行過，修改後不會再跑一次
			if isMigration(file) {
				found = append(found, clean("migration-修改或刪除既有檔案 "+file))
			}
			continue
		}
		if strings.HasSuffix(file, ".down.sql") {
			continue
		}
		body, err := git(repo, "show", "HEAD:"+file)
		if err != nil {
			return nil, nil, err
		}
		found = append(found, checkSQL(file, body)...)
	}
	return found, notes, nil
}

func checkSpec(repo, base, spec string, check func(old, cur []byte) ([]string, error)) (found, notes []string, err error) {
	if spec == "" {
		return nil, []string{"沒有設定 api_spec，沒有檢查 API"}, nil
	}
	patterns := strings.Split(spec, "\n")
	cur, err := matching(repo, "HEAD", patterns)
	if err != nil {
		return nil, nil, err
	}
	old, err := matching(repo, base, patterns)
	if err != nil {
		return nil, nil, err
	}
	// 每個樣式都要找得到檔案，避免路徑寫錯而一直沒有檢查
	for _, p := range patterns {
		if !cur.has(p) {
			return nil, nil, fmt.Errorf("%s 沒有加入 git，或已被移動，無法和舊版比較", p)
		}
	}
	if len(old.files) == 0 {
		return nil, []string{"主分支還沒有 " + strings.Join(patterns, "、") + "，這次先建立基準，沒有檢查 API"}, nil
	}
	// 只有一份時不加檔名，和先前同意過的例外一致
	many := len(patterns) > 1 || strings.Contains(spec, "*")
	add := func(file string, ids []string) {
		for _, id := range ids {
			if many {
				id = clean(file + " " + id)
			}
			found = append(found, id)
		}
	}
	for _, file := range old.files {
		if !cur.set[file] {
			add(file, []string{"API-整份定義檔被移除"})
		}
	}
	for _, file := range cur.files {
		n, err := readSpec(repo, "HEAD", file)
		if err != nil {
			return nil, nil, err
		}
		o := []byte(`{"swagger":"2.0"}`) // 新的服務：當成全部都是新增
		if old.set[file] {
			if o, err = readSpec(repo, base, file); err != nil {
				return nil, nil, err
			}
		}
		ids, err := check(o, n)
		if err != nil {
			return nil, nil, fmt.Errorf("%s：%w", file, err)
		}
		add(file, ids)
	}
	return found, nil, nil
}

type fileSet struct {
	files []string
	set   map[string]bool
}

func (f fileSet) has(pattern string) bool {
	re := globRegexp(pattern)
	for _, x := range f.files {
		if re.MatchString(x) {
			return true
		}
	}
	return false
}

func matching(repo, rev string, patterns []string) (fileSet, error) {
	s := fileSet{set: map[string]bool{}}
	out, err := git(repo, "ls-tree", "-r", "-z", "--name-only", rev)
	if err != nil {
		return s, err
	}
	for _, p := range patterns {
		re := globRegexp(p)
		for _, f := range strings.Split(out, "\x00") {
			if f != "" && !s.set[f] && re.MatchString(f) {
				s.set[f] = true
				s.files = append(s.files, f)
			}
		}
	}
	sort.Strings(s.files)
	return s, nil
}

// * 不跨目錄，** 可以跨目錄，和 git 的 :(glob) 相同
func globRegexp(p string) *regexp.Regexp {
	q := regexp.QuoteMeta(strings.TrimPrefix(p, "./"))
	q = strings.ReplaceAll(q, `\*\*/`, `(?:.*/)?`)
	q = strings.ReplaceAll(q, `\*\*`, `.*`)
	q = strings.ReplaceAll(q, `\*`, `[^/]*`)
	return regexp.MustCompile("^" + q + "$")
}

func globs(spec string) []string {
	var out []string
	for _, p := range strings.Split(spec, "\n") {
		out = append(out, ":(top,glob)"+strings.TrimPrefix(p, "./"))
	}
	return out
}

func readSpec(repo, rev, file string) ([]byte, error) {
	raw, err := git(repo, "show", rev+":"+file)
	if err != nil {
		return nil, err
	}
	if !strings.HasSuffix(file, ".go") {
		return []byte(raw), nil
	}
	s, err := swagTemplate(raw)
	if err != nil {
		return nil, fmt.Errorf("%s：%w", file, err)
	}
	return []byte(s), nil
}

var (
	tmplValue = regexp.MustCompile(`(:\s*)\{\{[^{}]*\}\}`)
	tmplText  = regexp.MustCompile(`\{\{[^{}]*\}\}`)
)

// 專案只有 commit swag 產生的 docs.go 時，從裡面的 docTemplate 取出定義
func swagTemplate(src string) (string, error) {
	f, err := parser.ParseFile(token.NewFileSet(), "docs.go", src, 0)
	if err != nil {
		return "", err
	}
	for _, d := range f.Decls {
		g, ok := d.(*ast.GenDecl)
		if !ok {
			continue
		}
		for _, sp := range g.Specs {
			v, ok := sp.(*ast.ValueSpec)
			if !ok || len(v.Names) != 1 || len(v.Values) != 1 || !strings.HasPrefix(v.Names[0].Name, "doc") {
				continue
			}
			if text, ok := constString(v.Values[0]); ok {
				return tmplText.ReplaceAllString(tmplValue.ReplaceAllString(text, "${1}null"), ""), nil
			}
		}
	}
	return "", errors.New("找不到 swag 產生的 docTemplate")
}

func constString(e ast.Expr) (string, bool) {
	switch x := e.(type) {
	case *ast.BasicLit:
		s, err := strconv.Unquote(x.Value)
		return s, err == nil
	case *ast.BinaryExpr:
		a, ok1 := constString(x.X)
		b, ok2 := constString(x.Y)
		return a + b, ok1 && ok2
	}
	return "", false
}

func git(repo string, args ...string) (string, error) {
	cmd := exec.Command("git", append([]string{"-C", repo}, args...)...)
	out, err := cmd.Output()
	if err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			err = fmt.Errorf("git %s：%s", args[0], strings.TrimSpace(string(ee.Stderr)))
		}
	}
	return string(out), err
}

// ---- migration ----

var (
	migrationName = regexp.MustCompile(`(?i)(^|/)[^/]*migrat[^/]*/|(^|/)\d+[^/]*\.sql$|\.up\.sql$`)
	downMark      = regexp.MustCompile(`(?im)^\s*--\s*(\+goose\s+down|\+migrate\s+down|migrate:down).*$`)
	spaces        = regexp.MustCompile(`\s+`)
	// IF NOT EXISTS 的資料表可能早就存在，不能當成這個檔案建立的
	createTable = regexp.MustCompile("(?i)^CREATE\\s+(?:TEMPORARY\\s+)?TABLE\\s+`?([\\w.]+)`?")
	testFile    = regexp.MustCompile(`(^|/)(testdata|test|tests|fixtures)/`)
	alterTable  = regexp.MustCompile("(?i)^ALTER\\s+(?:ONLINE\\s+)?TABLE\\s+`?([\\w.]+)`?")
	addNotNull  = regexp.MustCompile(`(?i)\bADD\s+(COLUMN\s+)?.*\bNOT\s+NULL\b`)
	notColumn   = regexp.MustCompile(`(?i)\bADD\s+(CONSTRAINT|PRIMARY|UNIQUE|INDEX|KEY|FULLTEXT|SPATIAL|FOREIGN|CHECK)\b`)
	hasDefault  = regexp.MustCompile(`(?i)\b(DEFAULT|AUTO_INCREMENT|GENERATED|AS\s*\()`)
	uniqueIndex = regexp.MustCompile("(?i)^CREATE\\s+UNIQUE\\s+INDEX\\s+\\S+\\s+(?:USING\\s+\\w+\\s+)?ON\\s+`?([\\w.]+)`?")
	stmtRules   = []struct {
		name string
		re   *regexp.Regexp
		data bool // 只在 migration 檔案檢查，避免誤判一般查詢檔
	}{
		{"migration-刪除資料庫", regexp.MustCompile(`(?i)^DROP\s+(DATABASE|SCHEMA)\b`), false},
		{"migration-刪除資料表", regexp.MustCompile(`(?i)^DROP\s+TABLE\b`), false},
		{"migration-清空資料表", regexp.MustCompile(`(?i)^TRUNCATE\b`), true},
		{"migration-刪除資料", regexp.MustCompile(`(?i)^DELETE\b`), true},
		{"migration-資料表改名", regexp.MustCompile(`(?i)^RENAME\s+TABLE\b`), false},
	}
	alterRules = []struct {
		name string
		re   *regexp.Regexp
	}{
		{"migration-資料表改名", regexp.MustCompile(`(?i)\bRENAME\s+(TO|AS)\b`)},
		{"migration-刪除欄位", regexp.MustCompile("(?i)\\bDROP\\s+(COLUMN\\b|`)")},
		{"migration-欄位改名", regexp.MustCompile(`(?i)\bRENAME\s+COLUMN\b`)},
		{"migration-改變欄位", regexp.MustCompile(`(?i)\b(CHANGE|MODIFY)\b`)},
		{"migration-新增限制，舊程式可能寫入失敗", regexp.MustCompile(`(?i)\bADD\s+(CONSTRAINT\s+(\S+\s+)?)?(UNIQUE|FOREIGN\s+KEY|CHECK)\b`)},
	}
	// MySQL 可以省略 COLUMN：DROP name
	dropBare = regexp.MustCompile(`(?i)\bDROP\s+([a-z_]\w*)`)
	dropSafe = map[string]bool{"column": true, "index": true, "key": true, "primary": true, "foreign": true, "constraint": true, "check": true, "default": true, "partition": true}
)

func isMigration(file string) bool { return migrationName.MatchString(file) }

// 移除註解與字串內容，讓規則只看得到語法。字串裡的 #、--、; 都不會被誤認
func stripSQL(s string) string {
	var b strings.Builder
	for i := 0; i < len(s); {
		c := s[i]
		switch {
		case c == '\'' || c == '"':
			i++
			for i < len(s) {
				if s[i] == '\\' {
					i += 2
					continue
				}
				if s[i] == c {
					if i+1 < len(s) && s[i+1] == c {
						i += 2
						continue
					}
					break
				}
				i++
			}
			i++
			b.WriteString("''")
		case c == '`':
			j := strings.IndexByte(s[i+1:], '`')
			if j < 0 {
				b.WriteString(s[i:])
				return b.String()
			}
			b.WriteString(s[i : i+j+2])
			i += j + 2
		case c == '#' || strings.HasPrefix(s[i:], "-- ") || strings.HasPrefix(s[i:], "--\n") || strings.HasPrefix(s[i:], "--\t"):
			for i < len(s) && s[i] != '\n' {
				i++
			}
		case strings.HasPrefix(s[i:], "/*"):
			// /*! … */ 是 MySQL 會執行的內容，要保留
			end := strings.Index(s[i:], "*/")
			if end < 0 {
				return b.String()
			}
			if strings.HasPrefix(s[i:], "/*!") {
				b.WriteString(" " + strings.TrimLeft(s[i+3:i+end], "0123456789") + " ")
			}
			i += end + 2
		default:
			b.WriteByte(c)
			i++
		}
	}
	return b.String()
}

func checkSQL(file, body string) []string {
	if i := downMark.FindStringIndex(body); i != nil {
		body = body[:i[0]]
	}
	body = stripSQL(body)
	created := map[string]bool{} // 這個檔案自己建立的資料表，怎麼改都不影響舊程式
	var out []string
	for _, st := range strings.Split(body, ";") {
		st = strings.TrimSpace(spaces.ReplaceAllString(st, " "))
		if st == "" {
			continue
		}
		if t := createTable.FindStringSubmatch(st); t != nil {
			if !strings.EqualFold(t[1], "IF") {
				created[strings.ToLower(t[1])] = true
			}
			continue
		}
		short := []rune(st)
		if len(short) > 90 {
			short = short[:90]
		}
		add := func(kind string) { out = append(out, clean(fmt.Sprintf("%s %s: %s", kind, file, string(short)))) }
		if t := uniqueIndex.FindStringSubmatch(st); t != nil && !created[strings.ToLower(t[1])] {
			add("migration-新增限制，舊程式可能寫入失敗")
		}
		for _, r := range stmtRules {
			if r.re.MatchString(st) && (!r.data || isMigration(file)) {
				add(r.name)
			}
		}
		t := alterTable.FindStringSubmatch(st)
		if t == nil || created[strings.ToLower(t[1])] {
			continue
		}
		for _, r := range alterRules {
			if r.re.MatchString(st) {
				add(r.name)
			}
		}
		for _, d := range dropBare.FindAllStringSubmatch(st, -1) {
			if !dropSafe[strings.ToLower(d[1])] {
				add("migration-刪除欄位")
			}
		}
		for _, cl := range splitClauses(st) {
			if addNotNull.MatchString(cl) && !notColumn.MatchString(cl) && !hasDefault.MatchString(cl) {
				add("migration-新增必填欄位沒有預設值")
			}
		}
	}
	return uniq(out)
}

// 以最外層的逗號切開 ALTER 的各個子句
func splitClauses(s string) []string {
	var out []string
	depth, start := 0, 0
	for i, r := range s {
		switch r {
		case '(':
			depth++
		case ')':
			depth--
		case ',':
			if depth == 0 {
				out = append(out, s[start:i])
				start = i + 1
			}
		}
	}
	return append(out, s[start:])
}

// ID 會經過 shell 與「 | 」分隔的檔案，去掉有特殊意義的字元
func clean(s string) string {
	return strings.TrimSpace(strings.Map(func(r rune) rune {
		if strings.ContainsRune("`$\"'\\;&|<>\n", r) {
			return -1
		}
		return r
	}, s))
}

func uniq(in []string) []string {
	sort.Strings(in)
	var out []string
	for i, s := range in {
		if i == 0 || s != in[i-1] {
			out = append(out, s)
		}
	}
	return out
}

// ---- Swagger 2.0 / OpenAPI 3.x ----

type obj = map[string]any

func compareSpecs(oldRaw, newRaw []byte) ([]string, error) {
	var o, n spec
	if err := o.load(oldRaw); err != nil {
		return nil, fmt.Errorf("舊的 API 定義：%w", err)
	}
	if err := n.load(newRaw); err != nil {
		return nil, fmt.Errorf("新的 API 定義：%w", err)
	}
	c := &comparer{old: &o, new: &n, same: map[string]bool{}}
	for key, op := range o.ops {
		nop, ok := n.ops[key]
		if !ok {
			c.add("API-移除", key, "")
			continue
		}
		c.operation(key, op, nop)
	}
	return uniq(c.out), nil
}

// 新增的 API 沒有標示需要登入，或既有 API 拿掉了登入要求。
// 公開的 API 要由使用者同意，避免忘記加上驗證。
func unprotected(oldRaw, newRaw []byte) ([]string, error) {
	var o, n spec
	if err := o.load(oldRaw); err != nil {
		return nil, fmt.Errorf("舊的 API 定義：%w", err)
	}
	if err := n.load(newRaw); err != nil {
		return nil, fmt.Errorf("新的 API 定義：%w", err)
	}
	var out []string
	for key, op := range n.ops {
		if op.secured {
			continue
		}
		if old, ok := o.ops[key]; !ok {
			out = append(out, clean("API-新增但沒有標示需要登入 "+key))
		} else if old.secured {
			out = append(out, clean("API-移除了登入要求 "+key))
		}
	}
	return uniq(out), nil
}

type operation struct {
	params    map[string]obj // "query limit" → 參數
	body      map[string]any // media type → schema
	bodyReq   bool
	responses map[string]map[string]any // status → media type → schema
	secured   bool
}

type spec struct {
	root obj
	v2   bool
	ops  map[string]operation
}

var pathParam = regexp.MustCompile(`\{[^}]*\}`)

func (s *spec) load(raw []byte) error {
	if err := json.Unmarshal(raw, &s.root); err != nil {
		return fmt.Errorf("不是有效的 JSON（請使用 swagger.json，不要用 yaml）：%w", err)
	}
	s.v2 = str(s.root["swagger"]) != ""
	if !s.v2 && str(s.root["openapi"]) == "" {
		return errors.New("找不到 swagger 或 openapi 版本")
	}
	prefix := ""
	if s.v2 {
		prefix = strings.TrimRight(str(s.root["basePath"]), "/")
	}
	s.ops = map[string]operation{}
	for p, v := range m(s.root["paths"]) {
		item := m(s.deref(v))
		for _, method := range []string{"get", "put", "post", "delete", "patch", "head", "options"} {
			if raw, ok := item[method]; ok {
				// 路徑參數改名不影響呼叫端
				key := strings.ToUpper(method) + " " + pathParam.ReplaceAllString(prefix+p, "{}")
				s.ops[key] = s.operation(m(raw), list(item["parameters"]))
			}
		}
	}
	return nil
}

func (s *spec) operation(op obj, shared []any) operation {
	r := operation{params: map[string]obj{}, body: map[string]any{}, responses: map[string]map[string]any{}}
	for _, raw := range append(append([]any{}, shared...), list(op["parameters"])...) {
		p := m(s.deref(raw))
		switch in := str(p["in"]); in {
		case "path":
		case "body":
			r.body["body"], r.bodyReq = p["schema"], p["required"] == true
		default:
			r.params[in+" "+str(p["name"])] = p
		}
	}
	if b := m(s.deref(op["requestBody"])); len(b) > 0 {
		r.bodyReq = b["required"] == true
		for mt, c := range m(b["content"]) {
			r.body[mt] = m(c)["schema"]
		}
	}
	for code, raw := range m(op["responses"]) {
		resp := m(s.deref(raw))
		r.responses[code] = map[string]any{}
		if s.v2 {
			if sc, ok := resp["schema"]; ok {
				r.responses[code]["body"] = sc
			}
			continue
		}
		for mt, c := range m(resp["content"]) {
			r.responses[code][mt] = m(c)["schema"]
		}
	}
	sec, ok := op["security"]
	if !ok {
		sec = s.root["security"]
	}
	r.secured = len(list(sec)) > 0
	return r
}

func (s *spec) deref(v any) any {
	for i := 0; i < 20; i++ {
		ref := str(m(v)["$ref"])
		if !strings.HasPrefix(ref, "#/") {
			return v
		}
		var cur any = s.root
		for _, k := range strings.Split(ref[2:], "/") {
			cur = m(cur)[strings.NewReplacer("~1", "/", "~0", "~").Replace(k)]
		}
		v = cur
	}
	return v
}

type schema struct {
	typ, format string
	nullable    bool
	enum        map[string]bool
	props       map[string]any
	required    map[string]bool
	items, addl any
}

// 展開 $ref 並合併 allOf（swag 的 Response{data=Order} 會產生 allOf）
func (s *spec) schema(v any, depth int) schema {
	x := m(s.deref(v))
	r := schema{format: str(x["format"]), props: map[string]any{}, required: map[string]bool{}, items: x["items"]}
	switch t := x["type"].(type) {
	case string:
		r.typ = t
	case []any: // OpenAPI 3.1
		var ts []string
		for _, e := range t {
			if str(e) == "null" {
				r.nullable = true
			} else {
				ts = append(ts, str(e))
			}
		}
		sort.Strings(ts)
		r.typ = strings.Join(ts, "/")
	}
	if x["nullable"] == true || x["x-nullable"] == true {
		r.nullable = true
	}
	if e := list(x["enum"]); len(e) > 0 {
		r.enum = map[string]bool{}
		for _, v := range e {
			r.enum[fmt.Sprint(v)] = true
		}
	}
	if a, ok := x["additionalProperties"].(obj); ok {
		r.addl = a
	}
	if depth < 10 {
		for _, sub := range list(x["allOf"]) {
			q := s.schema(sub, depth+1)
			if r.typ == "" {
				r.typ = q.typ
			}
			if r.format == "" {
				r.format = q.format
			}
			if r.enum == nil {
				r.enum = q.enum
			}
			if r.items == nil {
				r.items = q.items
			}
			if r.addl == nil {
				r.addl = q.addl
			}
			r.nullable = r.nullable || q.nullable
			for k, v := range q.props {
				r.props[k] = v
			}
			for k := range q.required {
				r.required[k] = true
			}
		}
	}
	for k, v := range m(x["properties"]) {
		r.props[k] = v
	}
	for _, k := range list(x["required"]) {
		r.required[str(k)] = true
	}
	if r.typ == "" && len(r.props) > 0 {
		r.typ = "object"
	}
	return r
}

type comparer struct {
	old, new *spec
	out      []string
	chain    []string        // 目前路徑上展開過的 $ref，用來停止遞迴型別
	same     map[string]bool // 確定沒有差異的 $ref，避免大型定義重複比較
	cut      int             // 因遞迴而略過的次數
}

func (c *comparer) add(kind, op, where string) {
	c.out = append(c.out, clean(strings.TrimSpace(kind+" "+op+" "+where)))
}

func (c *comparer) operation(key string, o, n operation) {
	if !o.secured && n.secured {
		c.add("請求-變成需要登入", key, "")
	}
	for name, p := range o.params {
		np, ok := n.params[name]
		if !ok {
			c.add("請求-參數移除", key, name)
			continue
		}
		if p["required"] != true && np["required"] == true {
			c.add("請求-參數變必填", key, name)
		}
		c.walk(key, name, paramSchema(p), paramSchema(np), false, 0)
	}
	for name, p := range n.params {
		if _, ok := o.params[name]; !ok && p["required"] == true {
			c.add("請求-新增必填參數", key, name)
		}
	}
	if len(o.body) == 0 && len(n.body) > 0 && n.bodyReq {
		c.add("請求-新增必填內容", key, "")
	}
	for mt, sc := range o.body {
		if nsc, ok := n.body[mt]; ok {
			c.walk(key, "請求內容", sc, nsc, false, 0)
		} else {
			c.add("請求-內容格式移除", key, mt)
		}
	}
	for code, ob := range o.responses {
		nb, ok := n.responses[code]
		if !ok {
			// 錯誤碼的文件常有增減，只有成功的回應算不相容
			if strings.HasPrefix(code, "2") || code == "default" {
				c.add("回應-狀態碼移除", key, code)
			}
			continue
		}
		for mt, sc := range ob {
			if nsc, ok := nb[mt]; ok {
				c.walk(key, code, sc, nsc, true, 0)
			} else {
				c.add("回應-內容移除", key, code+" "+mt)
			}
		}
	}
}

// v2 的參數把型別直接寫在參數上，v3 放在 schema
func paramSchema(p obj) any {
	if sc, ok := p["schema"]; ok {
		return sc
	}
	return p
}

func (c *comparer) walk(op, at string, ov, nv any, resp bool, depth int) {
	if depth > 12 || ov == nil {
		c.cut++
		return
	}
	if ref := str(m(ov)["$ref"]); ref != "" {
		key := fmt.Sprint(ref, " ", str(m(nv)["$ref"]), " ", resp)
		if c.same[key] {
			return
		}
		for _, k := range c.chain {
			if k == key {
				c.cut++
				return
			}
		}
		c.chain = append(c.chain, key)
		found, cut := len(c.out), c.cut
		defer func() {
			c.chain = c.chain[:len(c.chain)-1]
			if len(c.out) == found && c.cut == cut {
				c.same[key] = true
			}
		}()
	}
	o, n := c.old.schema(ov, 0), c.new.schema(nv, 0)
	side := "請求"
	if resp {
		side = "回應"
	}
	if o.typ != n.typ && o.typ != "" && !(!resp && o.typ == "integer" && n.typ == "number") {
		c.add(side+"-型別改變", op, fmt.Sprintf("%s: %s 改成 %s", at, o.typ, orAny(n.typ)))
		return
	}
	if o.format != n.format && o.format != "" {
		c.add(side+"-格式改變", op, fmt.Sprintf("%s: %s 改成 %s", at, o.format, orAny(n.format)))
	}
	if resp && !o.nullable && n.nullable {
		c.add("回應-可能變成 null", op, at)
	}
	if !resp && o.nullable && !n.nullable {
		c.add("請求-不再接受 null", op, at)
	}
	if resp && o.enum != nil {
		if n.enum == nil {
			c.add("回應-列舉值不再固定", op, at)
		}
		for v := range n.enum {
			if !o.enum[v] {
				c.add("回應-新增列舉值", op, at+": "+v)
			}
		}
	}
	if !resp && n.enum != nil {
		if o.enum == nil {
			c.add("請求-開始限制列舉值", op, at)
		}
		for v := range o.enum {
			if !n.enum[v] {
				c.add("請求-移除列舉值", op, at+": "+v)
			}
		}
	}
	for k, sub := range o.props {
		nsub, ok := n.props[k]
		if !ok {
			c.add(side+"-欄位移除", op, at+"."+k)
			continue
		}
		if resp && o.required[k] && !n.required[k] {
			c.add("回應-欄位變成可能沒有", op, at+"."+k)
		}
		c.walk(op, at+"."+k, sub, nsub, resp, depth+1)
	}
	if !resp {
		for k := range n.required {
			if !o.required[k] {
				c.add("請求-欄位變必填", op, at+"."+k)
			}
		}
	}
	if o.items != nil && n.items != nil {
		c.walk(op, at+"[]", o.items, n.items, resp, depth+1)
	}
	if o.addl != nil && n.addl != nil {
		c.walk(op, at+".*", o.addl, n.addl, resp, depth+1)
	}
}

func orAny(s string) string {
	if s == "" {
		return "未指定"
	}
	return s
}
func m(v any) obj      { x, _ := v.(obj); return x }
func list(v any) []any { x, _ := v.([]any); return x }
func str(v any) string { x, _ := v.(string); return x }
