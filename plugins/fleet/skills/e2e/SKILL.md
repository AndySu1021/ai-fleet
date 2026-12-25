---
description: 用 Docker Compose 對後端做 e2e 測試的方法與報告格式。用於 fleet 流程 QA 時。
---

# 後端 e2e

環境是 `compose.e2e.yml`，由 `scripts/e2e.sh` 啟動全新的 API、MySQL、Redis、Kafka，跑完全部刪除。
測試在 `test/e2e/`，開頭都有 `//go:build e2e`，只透過 HTTP 或 Kafka 和系統互動。

## 設計案例
每條 AC 至少一個測試，測試名稱帶 AC 編號，例如 `TestAC3_CannotExportOthersOrders`。再補上：
- 沒登入、別人的資料、過期的 token
- 空資料、剛好到上限、超過上限、格式錯誤
- 同一請求同時送出多次，結果只能生效一次
- 非同步流程：在期限內輪詢結果，不用固定 sleep
- 規格有寫的 Redis 或 Kafka 異常情況

用 `go test -v` 執行，才能確認重現 bug 的測試真的有跑。

bug 要用回報者的實際操作路徑寫一個測試，名稱帶票號，並確認周邊功能沒有被改壞。

改到既有 API 時，用舊版 app 的請求格式寫測試（名稱以 `TestCompat_` 開頭），逐一檢查舊版會讀的欄位名稱、型別與值。
既有的 `TestCompat_` 測試不可修改或刪除，除非規格明確說明該版本已停用。

## 寫法
- 每個測試自己建立資料並使用唯一的 ID，不依賴執行順序。
- 外部服務（金流、簡訊、Email）用 compose 裡的假服務。
- 斷言狀態碼以外，也要檢查實際結果，例如再查一次資料。

## 執行
先 commit。寫測試時用 `fleetctl test e2e`，最後用 `fleetctl verify` 在全新的 checkout 跑全部檢查。失敗時看 `tmp/fleet/<需求>/evidence/e2e.log`，先分清楚是產品問題還是測試環境問題。
環境問題（例如 port、映像檔下載失敗）自己修，修不好回報 BLOCKED，不要報成產品 bug。

e2e 不能證明承載量。規格有延遲或同時請求數的要求時，報告寫「需要壓力測試」，不要用本機數字宣稱達標。

## e2e 關閉時
專案設定可以關閉 e2e。這時不啟動 Docker，也不改 `test/e2e/`，但仍要獨立驗證每條 AC：
- 照上面的「設計案例」，用單元測試或專案現有的整合測試方式寫在 `*_test.go`，HTTP 用 `httptest`。先看 rd 已有的測試，只補缺少的情境。
- 全部 commit 後執行 `fleetctl verify`。
- 只有真的 MySQL、Redis、Kafka 才能證明的行為（交易、鎖、重複消費等），在報告寫「未驗證：e2e 已關閉」，不可以因為 mock 通過就寫成通過。

## qa-report.md
```
## QA 報告
commit：<完整 SHA>

| AC | 測試 | 結果 |
|---|---|---|

未驗證：
```
