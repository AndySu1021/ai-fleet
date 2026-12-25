# ai-fleet

這個 repo 是 plugin 的發布來源，名稱為 `ai-fleet`；裡面的 plugin 名稱是 `fleet`，所以指令是 `/fleet:…`。

Claude Code plugin：把需求從 Jira 票或一句話，帶到測試與審核都通過的 GitLab MR。
適用 Go、MySQL、Redis、Kafka，以及自架的 GitLab（免費版即可）。

## 換一個專案也能用嗎

plugin 只包含流程與關卡，不包含任何專案的規則。專案自己的事放在該專案的 repo：

| 放在哪裡 | 內容 |
|---|---|
| `CLAUDE.md` | 架構、寫法、命名、上線環境。**和 plugin 的通用建議衝突時，以它為準** |
| `.fleet/config.json` | 指令、分支規則、API 定義檔位置、要開哪些檢查 |
| `.fleet/rules/` | 使用過程中學到、你核准過的規則 |

換專案時只要[初始化](#初始化專案每個專案一次)，不用改 plugin。

| 專案 | 能不能用 |
|---|---|
| Go 後端，單一服務或一個 repo 多個服務 | 可以 |
| 單一主分支，或從多個 release 分支開發 | 可以 |
| 沒有 Jira、Swagger、Docker、Redis 或 Kafka | 可以，相關步驟會略過，MR 會寫明沒檢查什麼 |
| 前端或其他語言 | **目前不行**。安全掃描、bug 重現、新增函式盤點都是針對 Go 寫的 |
| GitHub 等 GitLab 以外的平台 | **目前不行**。開 MR 用的是 `glab` |

## 需要先安裝

- Claude Code 2.1.295 以上（`claude --version` 查看）、git 2.36 以上、jq
- `glab`，並登入公司的 GitLab：`glab auth login --hostname gitlab.example.com`
- Docker 與 Compose v2（e2e 用，關閉 e2e 就不需要）
- Go 與 C 編譯器（`go test -race` 需要）

## 發布（管理者做一次）

1. 把這個 repo 推到 GitLab。
2. 專案設定：
   - `main` 設為受保護分支，`Allowed to push and merge` 選 No one，`Allowed to merge` 選 Maintainers。
   - 沒有設定 CI 的專案**不要**開啟 Pipelines must succeed，否則 MR 會無法合併。
3. 使用 fleet 的每個專案也要同樣設定 `main`。
4. AI 使用的 `glab` 建議登入**角色為 Developer 的 Project Access Token**（scope：`api`、`write_repository`），而不是維護者的個人帳號。這樣就算本機的防護全部失效，AI 也無法合併。

## 安裝（每個人）

在 Claude Code 裡：

```text
/plugin marketplace add https://gitlab.example.com/team/ai-fleet.git
/plugin install fleet@ai-fleet
```

電腦要先存好能讀取該 repo 的 git 憑證，因為安裝時不會跳出密碼提示。

## 更新（每個人）

### 1. 更新 plugin

在終端機執行：

```bash
claude plugin marketplace update ai-fleet
claude plugin update fleet@ai-fleet
claude plugin list          # 確認版本號
```

更新後要**重新啟動 Claude Code** 才會生效。進行中的需求不受影響，重新啟動後輸入 `/fleet:start PROJ-123` 就會接續。

想自動更新的話，在 Claude Code 輸入 `/plugin`，到 Marketplaces 選 `ai-fleet`，開啟自動更新。

從本機資料夾安裝的人，直接更新資料夾內容後重新啟動即可，不需要執行上面的指令。

### 2. 更新專案內的設定（每個專案由一個人做）

遠端有 `release/*` 分支，而 `.fleet/config.json` 沒有 `base_branches` 的專案，要補上這個欄位（從 release 開發填 `["release/*"]`，只用主分支填 `[]`），否則無法建立新需求。

以下在版本說明有提到時才需要。在專案開一般的 `claude`，輸入：

```text
執行 fleetctl init，列出更新了哪些檔案
```

它只會補上缺少的檔案、`.gitignore` 與 git 的 pre-push hook，不會覆蓋你們改過的設定。
完成後 commit 並合併到主分支，因為新的 worktree 是從遠端主分支建立的。

### 沒有更新成功時

| 狀況 | 處理方式 |
|---|---|
| 版本號沒變 | 確認發版時有提高 `plugin.json` 的 `version`，再重新執行上面的指令 |
| 讀取 repo 失敗 | 先用 `git clone` 測試，確認不會跳出密碼提示 |
| 版本對了但行為沒變 | 完全關閉 Claude Code 後重新啟動 |
| 仍然不行 | 執行 `claude plugin uninstall fleet@ai-fleet`，再重新安裝 |

## 初始化專案（每個專案一次）

```text
claude
> /fleet:init
```

會依專案調整設定並實際跑一次測試，完成後把產生的檔案 commit 並合併到主分支。

`CLAUDE.md` 要寫明上線環境（新舊版會不會同時執行、共用哪些資料），沒寫時用最保守的方式判斷。

## 專案設定

`.fleet/config.json` 與 `.fleet/rules/` 合併到**基準分支**後才生效。基準分支就是主分支；使用 release 分支時是該需求選的那一個。

以下都可以省略：

| 設定 | 用途 | 範例 |
|---|---|---|
| `base_branches` | 從多個 release 分支開發。設定後，建立需求時要選從哪一個開始，MR 也開到同一個，這些分支都受保護。遠端有 `release/*` 分支時必填，只用主分支就填 `[]` | `["release/*"]` |
| `branch_name` | 需求分支的名稱。可用 `{key}`、`{slug}`、`{type}`（feat 或 fix）、`{base}`（基準分支最後一段） | `"{base}/{type}/{key}_{slug}"` |
| `api_spec` | API 定義檔，可以是清單，可用 `*` 與 `**`。支援 JSON 與 swag 產生的 `docs.go` | `["cmd/*/docs/swagger.json"]` |
| `commands.generate` | commit 前要跑的產生指令。執行後檔案和 commit 的不同就不通過 | `"make allbuild"` |

- 每個 release 分支都要有 `.fleet/`，建議也合併到預設分支，之後開的 release 就會帶著。
- 票改到下一個 release 時執行 `fleetctl base release/<新的>`，先前的檢查結果會作廢。

### 補齊 CLAUDE.md

```text
> /fleet:conventions
```

它會找出 `CLAUDE.md` 漏寫、模糊、矛盾、過時，或和程式不一致的地方，附上證據與建議文字，**你同意的才會寫入**。
平常開發時，角色發現慣例不清楚也會回報：影響這次做法的先問你，其他的在結束時整理成一個 MR 給你確認。

## 完整流程：從需求到 MR

五個角色分工。**只有 lead 和你對話**，其他四個由 lead 派出：planner 寫計畫、rd 寫程式、qa 測試、reviewer 審核。qa 與 reviewer 每次都是全新的，避免沿用先前的看法。

```mermaid
flowchart TD
    A["讀取需求：Jira 票或一句話"] --> B{"功能還是 bug"}
    B -->|功能| C["釐清問題，寫規格"]
    B -->|bug| D["找根本原因，寫修正規格"]
    C --> E{"你核准規格"}
    D --> E
    E -->|核准| F["planner 寫計畫"]
    F --> G["rd 用 TDD 實作"]
    G --> H["合併基準分支，qa 測試"]
    H -->|通過| I["reviewer 審核"]
    H -->|FAIL| G
    I -->|CHANGES| G
    I -->|PASS| J["push 並開 MR"]
    J --> K["retro（需要時）"]
    J --> L["你合併 MR"]
```

| 階段 | 誰做 | 做什麼 | 產出 |
|---|---|---|---|
| 1. 讀取需求 | lead | 建立這個需求的 worktree，判斷是功能或 bug，選基準分支，保存原始需求 | `source.md` |
| 2a. 釐清（功能） | lead、你、PM | 先查程式，只問答案會影響做法的問題。技術問題問你；業務問題擬成文字讓你轉給 PM。有擋開工的問題沒回答就停下來等 | `questions.md` |
| 2b. 診斷（bug） | lead、你 | 整理現象、找根本原因與影響範圍。查出不用改程式（設定、資料、操作問題或重複的票）時，到這裡結束 | `questions.md` |
| 3. 規格 | lead | 寫成可以用測試判定的驗收條件（AC-1、AC-2…） | `spec.md` |
| 4. 核准 | **你** | 看過規格，在確認視窗按下同意。之後除非遇到下面「什麼時候會停下來問你」的情況，自動做到開 MR | |
| 5. 計畫 | planner | 盤點可重用的現有程式，列出任務與每條 AC 對應的測試。改動小的 bug 由 lead 寫 | `plan.md` |
| 6. 實作 | rd | 每個任務先寫會失敗的測試，再實作到通過。交件前單元測試與安全檢查要過 | commit |
| 7. 測試 | lead、qa | 合併最新的基準分支後，針對每條 AC 寫 e2e（關閉時改寫單元或整合測試），再執行[本機檢查](#開-mr-前的本機檢查) | `qa-report.md` |
| 8. 審核 | reviewer | 只看規格與 diff，檢查兼容性、重複實作、安全、併發與 crash 風險 | `review.md` |
| 9. 開 MR | lead | 重讀 Jira 票，內容變了就先告訴你；沒變就 push 並開 MR。還有待確認的假設時開 Draft | MR |
| 10. 收尾 | lead、你 | 有插手紀錄、退回或是 bug 時做 retro，提出的規則另開 MR 給你核准。功能的 MR 由你合併 | `.fleet/` 的 MR |

產出的文件在 `tmp/fleet/<需求>/`。

**退回**：qa 或 reviewer 沒通過就交回 rd，修完從第 7 步重新開始。退回達到上限（預設 3 次）時停下來，由你決定是否繼續。

**bug 多一道要求**：要有測試能在修正前的程式上失敗、修正後通過。需要真的 MySQL、Redis、Kafka 才會發生的 bug，由 qa 先寫這個 e2e，rd 再修。確實無法自動重現時，要你同意才能略過。

**什麼時候會停下來問你**：規格矛盾或做法會改變驗收條件；需要規格沒授權的事（刪資料、破壞相容性、改權限或金流、新增付費服務）；角色回報做不下去或退回達到上限；既有程式看不出用途而且會影響做法。

**中途接手**：你隨時可以糾正或補充，lead 會記下來，由 retro 判斷要不要變成規則。改到驗收條件時，要重新核准規格。

## 日常使用

每個需求使用自己的 git worktree，可以同時開多個終端機處理不同的票。把這個函式加進 `~/.zshrc` 或 `~/.bashrc`：

```bash
fleet() {   # fleet PROJ-123   或   fleet export-csv 會員可以匯出訂單 CSV
  local n=$1; shift
  claude --worktree "$n" --name "$n" --agent fleet:lead "/fleet:start ${*:-$n}"
}
```

在專案的主工作目錄執行。中途離開後，再執行一次相同的指令就會回到同一個 worktree，並接續進度。
也可以用 `claude --agent fleet:lead` 啟動後輸入：

```text
> /fleet:start PROJ-123            有票
> /fleet:start 會員可以匯出訂單 CSV   沒票
> /fleet:start PROJ-456            bug 票，用法相同，會自動判斷
```

worktree 在 `.claude/worktrees/<編號>/`。MR 合併後用 `git worktree remove .claude/worktrees/<編號>` 清除。

Jira 票由你自己安裝的 Atlassian MCP 讀取，沒有安裝時會請你貼上票的內容。

AI 看不懂既有的函式、參數或欄位，而且答案會影響做法時，會先查程式與 git 紀錄，查不到才一次問完。你的回答會在同一張票寫成註解；不適合寫註解的，由 retro 寫進 `CLAUDE.md`，所有角色都會讀。這部分靠 AI 遵守，不是程式強制。

## 檔案放哪裡

| 位置 | 內容 | 進 git |
|---|---|---|
| `tmp/fleet/<需求>/` | 原始需求、問題、規格、計畫、測試與審核紀錄 | 否，規格與結論會寫進 MR 描述 |
| `.fleet/` | 專案設定，以及學到的規則、決策、回顧 | 是 |

`tmp/fleet` 可用 `artifacts_dir` 改到其他專案內的位置。在 worktree 裡的文件會自動同步到主工作目錄的 `tmp/fleet/`，所以 worktree 被刪除也能還原。換電腦或刪除主工作目錄的 `tmp/` 前，未開 MR 的需求文件要自己備份。

## 哪些事由程式強制

| 規則 | 怎麼做到 |
|---|---|
| 規格由人核准 | `fleetctl approve` 需要確認視窗留下的一次性憑證，換個寫法也繞不過；核准後改動規格就失效 |
| 不能跳關 | 前一關沒有「目前 commit」的通過紀錄，就不能派下一個角色或開 MR |
| 沒驗證過的程式不能離開本機 | git 的 pre-push hook 檢查要推送的 commit，沒通過 `fleetctl verify` 與審核就推不出去，不論用什麼指令或分支名稱 |
| 不能為了通過而改檢查 | 測試指令、掃描工具與規則都讀基準分支的版本；分支改到檢查設定時要你同意 |
| RD 交件前測試與安全檢查要過 | 沒過會被要求繼續，最多 3 次 |
| 角色只改自己的檔案 | 寫檔時擋下，交件時再用 git 核對一次，用 Bash 改也會被發現。你自己改的程式，下次派工時會問你要不要納入 |
| 不會無止盡重試 | 退回達到上限後不能再派工，直到你同意 |
| bug 真的有重現 | 把測試放到修正前的程式上執行，必須失敗；修正後同一個測試必須真的執行並通過 |
| 向下兼容 | 比對 API 定義與新增的 migration，有不相容就過不了單元測試關卡，只有使用者能同意例外 |
| 不重複造輪子 | 新增的每個函式與型別都要在審核中說明為什麼不能用現有的，漏寫就無法通過 |
| 不 push 到受保護分支、不合併 | 對應指令與工具會被擋下 |
| Jira 寫入要你逐次同意 | 只有 lead 能留言、改票、建票，每次都會跳出確認視窗列出內容；其他角色與不認得的工具會被擋下 |

這些是防止疏漏，不是安全邊界。檢查紀錄存在自己的電腦上，刻意要繞過仍然做得到，例如寫一支程式去改紀錄檔。
真正的邊界是 GitLab 權限：主分支不能直接 push、合併由人執行、AI 使用的權杖只給 Developer。

## 開 MR 前的本機檢查

`fleetctl verify` 會用目前的 commit 建立**全新的 checkout**，在裡面執行全部檢查，完成後移除。沒 commit 的檔案或只有自己電腦才有的設定，在這裡都不存在。

| 檢查 | 內容 |
|---|---|
| 單元測試 | `go vet`、`go test -race`、向下兼容 |
| 機密外洩 | `gitleaks` 掃描分支的每一個 commit，後來刪掉的、合併時帶入的也算。MR 描述與 retro 送出前也會掃描 |
| 程式弱點 | `gosec`，只看這次改動的行，中度以上才擋 |
| 已知漏洞 | `govulncheck`，只擋程式真的會呼叫到的 |
| API 登入 | 新增的 API 在 Swagger 沒有標示需要登入，或拿掉了登入要求 |
| 檢查設定 | 改到 `.fleet/config.json`、`scripts/e2e.sh`、`compose.e2e.yml` 或 gitleaks 設定時要你同意 |
| e2e | 獨立的 Docker 環境 |

接著由 reviewer 逐項填寫 SEC-1 到 SEC-10 的安全檢查表，缺一項就無法通過。

- 任何一項之後又有新的 commit，就要全部重跑。
- 基準分支更新後和你的分支改到相同檔案，或兩邊都新增 migration，要先合併再重跑。沒有重疊就不用。
- 工具無法執行（例如連不到 `vuln.go.dev`）視為沒通過，也不能用例外略過。內網真的無法使用時，在基準分支的設定加上 `"skip_checks": ["govulncheck"]`，MR 會寫明沒有檢查。
- 誤判或公開的 API 由使用者用 `fleetctl security-allow` 同意，只對那一處有效。紀錄在 `.fleet/security-allow.txt`，也會寫進 MR。
- 掃描工具用 `go run` 下載固定版本，第一次較慢。要改用本機已安裝的版本，在 `.fleet/config.json` 設定 `"tools": {"gitleaks": "gitleaks"}`。
- repo 有多個 Go 模組時，用 `"go_modules": [".", "services/x"]` 列出，否則只掃描根目錄的模組。
- 專案原本就有的 `pre-push` hook 會保留並先執行。使用 husky、lefthook 或 `core.hooksPath` 時，`fleetctl init` 會顯示要加的一行。
- 和需求無關的分支不受影響，照常 push。你自己確定要略過時可以用 `git push --no-verify`，AI 不行。

## 開啟或關閉 e2e

在 `.fleet/config.json` 設定，AI 不能在需求分支裡自己關掉：

```json
"e2e": false
```

| | 開啟（預設） | 關閉 |
|---|---|---|
| QA | 寫 e2e，用 Docker 執行 | 改寫單元或整合測試，不啟動 Docker |
| push 與開 MR | 需要 e2e 通過 | 不需要，其他檢查照舊 |
| MR 描述 | 列出 e2e 結果 | 寫明沒有檢查 e2e，以及哪些行為未驗證 |

- 用 `fleetctl status` 看目前是否開啟。還沒看到改變時先執行 `git fetch origin`。
- 進行中的需求也會套用。重新開啟後，還沒開 MR 的需求要重跑 `fleetctl verify`。
- 關閉後，交易、鎖、Kafka 重複消費這類要靠真實服務才會出現的問題比較容易漏掉。
- 已經用 e2e 重現的 bug，關閉後要改用單元或整合測試重現。

## 向下兼容檢查

新增的 migration 一律檢查。API 要在 `.fleet/config.json` 設定 `api_spec` 才檢查，支援 Swagger 2.0 與 OpenAPI 3.x 的 JSON。定義檔由指令產生時，再加上 `commands.api_spec`（`commands` 裡原有的設定要保留）：

```json
"api_spec": "docs/swagger.json",
"commands": {
  "api_spec": "go run github.com/swaggo/swag/cmd/swag@v1.16.4 init -g cmd/server/main.go -o docs"
}
```

- 定義檔要進 git。有設定 `commands.api_spec` 時，檢查會重新產生一次，和已 commit 的內容不同就失敗。
- 比較的基準是分支從基準分支分出來的那個版本。
- 檢查不到：註解沒寫清楚的地方、意思改變但名稱沒變的欄位、不是 `.sql` 的 migration。這些由審核負責。
- 沒有設定 `api_spec` 時不檢查 API，MR 描述會寫明。

## 注意事項

- 不想強制使用 worktree 時，把 `.fleet/config.json` 的 `require_worktree` 設為 `false`，但一個工作目錄一次仍只能做一個需求。
- worktree 隔離的是檔案與分支。e2e 每次用獨立的 Docker 環境，也不會互相影響，但同時跑多份會佔用較多記憶體。本機手動啟動的服務（固定 port、共用的開發資料庫）仍會互相影響。
- 開發用的主分支不是 GitLab 的預設分支時，在預設分支的 `.fleet/config.json` 設定 `main_branch`。`fleetctl status` 會顯示目前用的主分支。
- 一張票要接在另一張還沒合併的票後面做時，可以從那個分支開新分支。但 MR 會包含兩張票的改動，建議等前一張合併後再開。
- 使用公司私有 Go 模組時，e2e 映像檔需要另外設定 `GOPRIVATE` 與憑證，或使用 `vendor/`。
- plugin 含有 `bin/`，只能用在 Claude Code，不能透過 claude.ai 的組織設定發布。

## 修改與發版（維護者）

要執行的測試與發版步驟見 `CLAUDE.md`。發版後通知團隊依「更新」一節操作。
