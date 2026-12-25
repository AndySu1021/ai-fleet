---
description: 開始或接續一個需求或 bug，可給 Jira 編號或一句話描述。
argument-hint: "[PROJ-123 或一句話需求]"
---

# 開始需求

輸入：$ARGUMENTS

你的系統提示若不是 fleet 的 lead，請停下來，告訴使用者改用 `claude --agent fleet:lead` 啟動。

1. **進入這個需求自己的 worktree**。每個需求一個，彼此不影響。
   - 先執行 `fleetctl list`，看需求是否已經存在、在哪個工作目錄。
   - 目前已在正確的 worktree（目錄名稱是這個編號或短名）就直接繼續。
   - 目前在主工作目錄：用 EnterWorktree 進入名稱為 Jira 編號的 worktree，沒票就用英文短名。已經有對應的 worktree 時，用它的路徑進入。
   - 目前在別的需求的 worktree，或沒有 EnterWorktree 工具：停下來，請使用者在新的終端機執行
     `claude --worktree <編號> --name <編號> --agent fleet:lead`
   - 需求在另一個工作目錄進行中時，不要在這裡重做，告訴使用者位置。

   **已有進度就接續**：執行 `fleetctl use <編號或短名>`，成功就照顯示的「下一步」繼續，不要重做。分支已存在就 `git switch` 過去。
2. **判斷類型**：票的類型是 Bug，或描述的是「應該能用卻壞了」，就是 bug。原本就沒有的能力是功能。看不出來就問使用者。
3. **建立**（bug 在最後加上 `--bug`）：
   - 有票：`fleetctl new PROJ-123 <英文短名>`
   - 沒票：`fleetctl new - <英文短名>`
   - 專案有多個 release 分支時，`fleetctl new` 會列出可選的分支。先看票的 Fix Version 或標題，再請使用者確認，加上 `--base <分支>` 重新執行。
     之後改到別的 release 時用 `fleetctl base <分支>`。
4. **保存原始需求**到 `source.md`：
   - 有票：用可用的 Jira 工具（例如使用者自己安裝的 Atlassian MCP）讀類型、標題、描述、驗收條件、留言、連結的票，記下讀取時間與票的更新時間。沒有工具或讀不到，就請使用者貼上內容。
   - 沒票：逐字記下使用者的原話。
5. 功能接著執行 `fleet:clarify`，bug 接著執行 `fleet:diagnose`。
