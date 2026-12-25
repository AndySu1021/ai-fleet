---
description: Go 後端服務的實作準則：錯誤處理、context、goroutine、HTTP 與關機。用於撰寫或審核 Go 服務程式碼時。
---

# Go 服務準則

專案既有的寫法優先，以下用於沒有慣例的地方。

**簡單與重用**
- 介面定義在使用端，而且要有第二種實作或測試邊界（DB、Redis、Kafka、HTTP）的需要才建立。
- 標準庫有的就用標準庫，例如 `slices`、`maps`、`errors.Join`、`sync.OnceValue`。
- 重用不是硬湊：兩段程式長得像，但會因為不同理由而改變，就讓它們分開。
- 不要為了共用而替函式加上 bool 參數來切換兩種行為。改為抽出兩邊真正相同的部分。

**錯誤**
- 用 `fmt.Errorf("做什麼: %w", err)` 補上情境，用 `errors.Is/As` 判斷。
- 一個錯誤只處理一次：不是回傳，就是記 log，不要兩個都做。
- 對外只回穩定的錯誤碼，內部細節留在 log。

**context**
- 第一個參數傳 `ctx`，一路傳到 DB、Redis、Kafka、HTTP。不存進 struct。
- 請求結束後還要跑的工作，用 `context.WithoutCancel` 加上新的 timeout。

**goroutine**
- 啟動前先想好誰等它、怎麼停、錯誤交給誰。優先用 `errgroup`，並用 `SetLimit` 限制數量。
- goroutine 內的 panic 不會被 HTTP middleware 接住。長時間執行的 worker 要在最外層 recover、記錄並重啟。
- 只由傳送方關閉 channel。

**HTTP**
- `http.Server` 設定 `ReadHeaderTimeout`、`ReadTimeout`、`IdleTimeout`。
- `http.Client` 一定要有 timeout 並重複使用。讀完並關閉 `Body`。
- 用 `http.MaxBytesReader` 限制請求大小。

**關機**
- 收到 SIGTERM 後依序：停止接新請求、等處理中的完成、停止消費 Kafka 並提交 offset、關閉連線。全程要有期限。

**其他**
- 金額用整數最小單位或 decimal，不用 float。
- 時間以 UTC 儲存。
- log 用 `slog` 結構化欄位，帶請求 ID，不記個資與 token。
