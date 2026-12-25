---
description: 在 Go 服務使用 Kafka 的準則：冪等消費、offset、重試、DLQ、順序與 outbox。用於新增或修改 producer、consumer 時。
---

# Kafka 準則

預設把投遞視為**至少一次**：訊息會重複，消費者必須冪等。

**producer**
- 重要訊息用 `acks=all` 並開啟冪等 producer。
- 需要順序的訊息用同一個 key，例如訂單 ID。順序只在同一個 partition 內成立，增加 partition 會改變 key 的分配。
- DB 寫入後要發訊息時用 **outbox**：同一個交易寫入 outbox 表，再由背景程式送出。直接「先寫 DB 再送 Kafka」會在中間當機時遺失。
- 檢查非同步送出的錯誤，關機前 flush。

**consumer**
- 處理完成才提交 offset。同一 partition 並行處理時，只能提交到「前面都已完成」的位置。
- 冪等：用事件 ID 寫入唯一鍵表，和業務更新放在同一個交易；或用狀態條件更新。
- 處理時間要短於 `max.poll.interval.ms`，否則會被踢出群組並重複消費。
- 重新分配 partition 時，先完成或放棄手上的工作再交出。

**失敗**
- 暫時性錯誤：有上限的退避重試。
- 永久性錯誤（格式錯、資料不存在）：直接送 DLQ，附上原始 topic、partition、offset 與錯誤，再提交 offset。
- 一則壞訊息不能永遠擋住整個 partition。DLQ 要有告警與重放方法。

**訊息格式**
- 包含事件 ID、類型、版本、發生時間。只新增選填欄位，不改既有欄位的意思。

**上線**
- 新 topic 要寫明 partition 數、保留時間、預估流量，並監控 consumer lag。
