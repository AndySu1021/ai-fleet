package main

import (
	"reflect"
	"strings"
	"testing"
)

const v2 = `{"swagger":"2.0","basePath":"/api","paths":{
"/orders/{id}":{"get":{"parameters":[{"in":"path","name":"id","required":true,"type":"integer"},{"in":"query","name":"lang","type":"string"}],
 "responses":{"200":{"description":"ok","schema":{"allOf":[{"$ref":"#/definitions/Resp"},{"type":"object","properties":{"data":{"$ref":"#/definitions/Order"}}}]}},"404":{"description":"x"}}}},
"/orders":{"post":{"parameters":[{"in":"body","name":"b","required":true,"schema":{"$ref":"#/definitions/Create"}}],"responses":{"201":{"description":"ok"}}}}},
"definitions":{"Resp":{"type":"object","properties":{"code":{"type":"integer"}}},
"Order":{"type":"object","required":["id"],"properties":{"id":{"type":"integer","format":"int64"},"userName":{"type":"string"},"status":{"type":"string","enum":["NEW","PAID"]},"items":{"type":"array","items":{"$ref":"#/definitions/Item"}},"parent":{"$ref":"#/definitions/Order"}}},
"Item":{"type":"object","properties":{"sku":{"type":"string"}}},
"Create":{"type":"object","required":["sku"],"properties":{"sku":{"type":"string"},"kind":{"type":"string","enum":["A","B"]}}}}}`

const v3 = `{"openapi":"3.0.3","paths":{"/u":{"get":{"responses":{"200":{"content":{"application/json":{"schema":{"$ref":"#/components/schemas/U"}}}}}},
"post":{"requestBody":{"content":{"application/json":{"schema":{"$ref":"#/components/schemas/U"}}}},"responses":{"200":{"description":"ok"}}}}},
"components":{"schemas":{"U":{"type":"object","properties":{"name":{"type":"string"},"age":{"type":"integer"}}}}}}`

func TestCompare(t *testing.T) {
	const get, post = "GET /api/orders/{}", "POST /api/orders"
	for _, tc := range []struct {
		name, spec, from, to string
		want                 []string
	}{
		{"沒有改變", v2, "", "", nil},
		{"新增欄位", v2, `"sku":{"type":"string"}}},`, `"sku":{"type":"string"},"qty":{"type":"integer"}}},`, nil},
		{"路徑參數改名", v2, `/orders/{id}`, `/orders/{orderId}`, nil},
		{"回應欄位改名", v2, `"userName"`, `"displayName"`, []string{"回應-欄位移除 " + get + " 200.data.userName"}},
		{"巢狀陣列欄位改名", v2, `"Item":{"type":"object","properties":{"sku"`, `"Item":{"type":"object","properties":{"code"`, []string{"回應-欄位移除 " + get + " 200.data.items[].sku"}},
		{"型別改變", v2, `"code":{"type":"integer"}`, `"code":{"type":"string"}`, []string{"回應-型別改變 " + get + " 200.code: integer 改成 string"}},
		{"必有變可能沒有", v2, `"required":["id"],`, ``, []string{"回應-欄位變成可能沒有 " + get + " 200.data.id"}},
		{"可能變成 null", v2, `"userName":{"type":"string"}`, `"userName":{"type":"string","x-nullable":true}`, []string{"回應-可能變成 null " + get + " 200.data.userName"}},
		{"回應新增列舉值", v2, `["NEW","PAID"]`, `["NEW","PAID","REFUND"]`, []string{"回應-新增列舉值 " + get + " 200.data.status: REFUND"}},
		{"請求移除列舉值", v2, `["A","B"]`, `["A"]`, []string{"請求-移除列舉值 " + post + " 請求內容.kind: B"}},
		{"請求新增列舉值", v2, `["A","B"]`, `["A","B","C"]`, nil},
		{"請求變必填", v2, `"required":["sku"]`, `"required":["sku","kind"]`, []string{"請求-欄位變必填 " + post + " 請求內容.kind"}},
		{"參數移除", v2, `,{"in":"query","name":"lang","type":"string"}`, ``, []string{"請求-參數移除 " + get + " query lang"}},
		{"新增必填參數", v2, `{"in":"query","name":"lang","type":"string"}`, `{"in":"query","name":"lang","type":"string"},{"in":"header","name":"X-T","type":"string","required":true}`, []string{"請求-新增必填參數 " + get + " header X-T"}},
		{"移除 API", v2, `"/orders":{"post"`, `"/orders2":{"post"`, []string{"API-移除 " + post}},
		{"錯誤碼文件移除不算", v2, `,"404":{"description":"x"}`, ``, nil},
		{"變成需要登入", v2, `"basePath":"/api",`, `"basePath":"/api","security":[{"k":[]}],`, []string{"請求-變成需要登入 " + get, "請求-變成需要登入 " + post}},
		{"v3 改名影響請求與回應", v3, `"name"`, `"title"`, []string{"回應-欄位移除 GET /u 200.name", "請求-欄位移除 POST /u 請求內容.name"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if tc.from != "" && !strings.Contains(tc.spec, tc.from) {
				t.Fatal("測試資料沒有包含要替換的文字")
			}
			got, err := compareSpecs([]byte(tc.spec), []byte(strings.Replace(tc.spec, tc.from, tc.to, 1)))
			if err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(got, tc.want) {
				t.Errorf("\n得到 %q\n預期 %q", got, tc.want)
			}
		})
	}
	if _, err := compareSpecs([]byte("swagger: '2.0'"), []byte(v2)); err == nil {
		t.Error("yaml 應該回報錯誤，不能當成沒有差異")
	}
}

func TestGlob(t *testing.T) {
	for _, tc := range []struct {
		pattern, file string
		want          bool
	}{
		{"cmd/*/docs/swagger.json", "cmd/admin/docs/swagger.json", true},
		{"cmd/*/docs/swagger.json", "cmd/a/b/docs/swagger.json", false},
		{"cmd/**/swagger.json", "cmd/a/b/docs/swagger.json", true},
		{"**/swagger.json", "swagger.json", true},
		{"./docs/swagger.json", "docs/swagger.json", true},
		{"docs/swagger.json", "docs/swaggerxjson", false},
	} {
		if got := globRegexp(tc.pattern).MatchString(tc.file); got != tc.want {
			t.Errorf("%s 對 %s = %v", tc.pattern, tc.file, got)
		}
	}
}

func TestSwagTemplate(t *testing.T) {
	src := "package docs\n\nimport \"github.com/swaggo/swag\"\n\nconst docTemplateadmin = `{\n    \"schemes\": {{ marshal .Schemes }},\n    \"swagger\": \"2.0\",\n" +
		"    \"info\": {\"description\": \"{{escape .Description}} 用 ` + \"`\" + `x` + \"`\" + `\"},\n    \"basePath\": \"{{.BasePath}}\",\n    \"paths\": {\"/u\": {\"get\": {\"responses\": {}}}}\n}`\n\nvar X = 1\n"
	out, err := swagTemplate(src)
	if err != nil {
		t.Fatal(err)
	}
	var s spec
	if err := s.load([]byte(out)); err != nil {
		t.Fatalf("%v\n%s", err, out)
	}
	if _, ok := s.ops["GET /u"]; !ok {
		t.Fatalf("沒有讀到 API：%v", s.ops)
	}
	if _, err := swagTemplate("package docs\n"); err == nil {
		t.Fatal("找不到定義時應該失敗")
	}
}

func TestUnprotected(t *testing.T) {
	const old = `{"swagger":"2.0","paths":{"/a":{"get":{"security":[{"k":[]}]}},"/pub":{"get":{}}}}`
	const cur = `{"swagger":"2.0","paths":{"/a":{"get":{}},"/pub":{"get":{}},"/new":{"post":{}},"/ok":{"post":{"security":[{"k":[]}]}}}}`
	got, err := unprotected([]byte(old), []byte(cur))
	want := []string{"API-新增但沒有標示需要登入 POST /new", "API-移除了登入要求 GET /a"}
	if err != nil || !reflect.DeepEqual(got, want) {
		t.Errorf("得到 %q %v，預期 %q", got, err, want)
	}
}

func TestSQL(t *testing.T) {
	for sql, want := range map[string]string{
		"ALTER TABLE o ADD c VARCHAR(7) DEFAULT '#fff', DROP COLUMN b": "刪除欄位",
		"ALTER TABLE o ADD n INT NOT NULL COMMENT 'default store id'":  "新增必填",
		"ALTER TABLE o ADD UNIQUE KEY uk (email)":                      "新增限制",
		"ALTER TABLE o ADD CONSTRAINT c UNIQUE (a)":                    "新增限制",
		"CREATE UNIQUE INDEX uk ON o (email)":                          "新增限制",
		"CREATE TABLE x (a INT); ALTER TABLE x ADD UNIQUE KEY uk (a)":  "",
		"CREATE TABLE x (a INT); CREATE UNIQUE INDEX uk ON x (a)":      "",
		"DROP DATABASE app": "刪除資料庫",
		"DELETE FROM o":     "刪除資料",
		"INSERT INTO o VALUES ('DROP TABLE o; it''s -- fine')":                 "",
		"/*!40101 DROP TABLE o */":                                             "刪除資料表",
		"ALTER TABLE o ADD COLUMN note VARCHAR(20) NULL":                       "",
		"ALTER TABLE o ADD COLUMN n INT NOT NULL DEFAULT 0":                    "",
		"ALTER TABLE o ADD COLUMN n INT NOT NULL":                              "新增必填",
		"ALTER TABLE o ADD COLUMN a INT NOT NULL, ADD COLUMN b INT DEFAULT 1":  "新增必填",
		"ALTER TABLE o ADD n DECIMAL(10,2) NOT NULL":                           "新增必填",
		"CREATE TABLE x (id BIGINT NOT NULL PRIMARY KEY, a INT NOT NULL)":      "",
		"ALTER TABLE o ADD INDEX i (a), DROP INDEX j":                          "",
		"alter table o\n  drop column a":                                       "刪除欄位",
		"ALTER TABLE o DROP a":                                                 "刪除欄位",
		"ALTER TABLE o DROP `a`":                                               "刪除欄位",
		"ALTER TABLE o RENAME COLUMN a TO b":                                   "欄位改名",
		"ALTER TABLE o RENAME TO p":                                            "資料表改名",
		"ALTER TABLE o MODIFY a VARCHAR(10)":                                   "改變欄位",
		"DROP TABLE o":                                                         "刪除資料表",
		"-- DROP TABLE o\nSELECT 1":                                            "",
		"-- +goose Up\nALTER TABLE o ADD a INT;\n-- +goose Down\nDROP TABLE o": "",
		"UPDATE o SET note='x' WHERE id=1":                                     "",
	} {
		got := strings.Join(checkSQL("migrations/1.sql", sql+";"), "\n")
		if (want == "") != (got == "") || !strings.Contains(got, want) {
			t.Errorf("%s\n得到 %q，預期包含 %q", sql, got, want)
		}
	}
}

func TestSQLQueryFile(t *testing.T) {
	if got := checkSQL("queries/order.sql", "DELETE FROM o WHERE id = ?;"); got != nil {
		t.Errorf("一般查詢檔不該被當成 migration：%q", got)
	}
}
