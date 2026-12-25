---
description: 在 Go 服務使用 MySQL（InnoDB）的準則：交易、鎖、索引、連線池與 migration。用於新增或修改 SQL、資料表時。
---

# MySQL 準則

**交易與鎖**
- 交易要短，裡面不呼叫外部服務、不送 Kafka。
- 先讀再寫改用條件更新並檢查影響列數：`UPDATE … SET stock = stock - ? WHERE id = ? AND stock >= ?`。做不到再用 `SELECT … FOR UPDATE`。
- 防重複靠唯一鍵，不靠先查有沒有。
- 多筆更新固定順序，減少死鎖。死鎖（1213）要重試整個交易並限制次數。鎖等待逾時（1205）預設只回滾該語句，要先明確 rollback 再重試。
- 預設隔離等級 REPEATABLE READ 下，一般 SELECT 讀的是快照。要讀到最新值並鎖定，用 `FOR UPDATE`。

**查詢**
- 新查詢用 `EXPLAIN` 確認索引。複合索引依「等值條件、範圍或排序」排列。
- 不在迴圈內逐筆查詢。大量資料用主鍵往後翻頁，不用大 `OFFSET`。
- `IN` 清單要限制長度，並處理空清單。

**database/sql**
- 設定 `SetMaxOpenConns`、`SetMaxIdleConns`、`SetConnMaxLifetime`。所有實例的連線總數要低於 MySQL 上限。
- `defer rows.Close()`，迴圈後檢查 `rows.Err()`。
- `defer tx.Rollback()` 放在 `BeginTx` 成功之後，提交後再呼叫也無害。
- 交易內一律用 `tx`，不小心用 `db` 會拿到另一條連線，可能卡死。
- DSN 加 `parseTime=true`，時區統一為 UTC。

**migration**
- 舊版程式要能在新結構上執行：先加欄位、程式雙寫、補資料、切換讀取，最後才刪舊欄位，分多次上線。
- 大表用 `ALGORITHM=INSTANT` 或 `INPLACE, LOCK=NONE`，不支援就改用線上工具，並列為風險。
- 補資料分批，每批提交。
- 新增的欄位寫上 `COMMENT`，說明用途與狀態值的意思。
- MySQL 的 DDL 會自動提交，失敗不會整批還原，所以每個 migration 只做一件事。
