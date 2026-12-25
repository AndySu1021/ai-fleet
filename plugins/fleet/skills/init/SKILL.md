---
description: 在目前專案初始化 fleet 開發流程：設定檔、權限、e2e 環境與 git hook。
disable-model-invocation: true
---

# 初始化 fleet

請在一般的 `claude` session 執行，不要用 lead 角色，因為 lead 不能改專案檔案。

1. 確認在 git repo 內，而且工作目錄乾淨。有 `jq`、`glab`、`docker` 沒安裝就告訴使用者。
2. 執行 `fleetctl init`。它只新增不存在的檔案，並列出略過的檔案。
3. 讀專案的 `go.mod`、`Makefile`、`Dockerfile`、migration 目錄與設定載入方式，把範本改成這個專案能用的內容：
   - `.fleet/config.json`：`commands.unit`、`commands.e2e`
   - **先讀 `CLAUDE.md` 與 `Makefile`**，專案已有的指令與慣例直接沿用，不要另外發明。和使用者確認下面三項：
     - `base_branches`：從 release 分支開發時填樣式，例如 `["release/*"]`，建立需求時就要指定從哪一個開始。只有一個主分支就不用加，並確認 `main_branch`；但遠端有 `release/*` 分支時要明確填 `[]`，否則 `fleetctl new` 會停下。
     - `branch_name`：可用 `{key}`（票號）、`{slug}`、`{type}`（feat 或 fix）、`{base}`（基準分支的最後一段）。例如 `{base}/{type}/{key}_{slug}` 會是 `r0066/feat/PROJ-123_export-csv`。
     - `commands.generate`：commit 前要跑的產生指令（wire、swagger、mock、protobuf 等）。執行後檔案和 commit 的不同就算失敗。沒有就留空。
   - API 定義：一個 repo 有多個服務時，`api_spec` 可以是清單，也可用萬用字元，例如 `["cmd/*/docs/swagger.json"]`。先用 `git ls-files` 確認符合到的檔案正確。
     沒有 commit JSON、只有 swag 產生的 `docs.go` 時，直接填 `docs.go` 的路徑。`commands.generate` 已經會產生定義檔時，`commands.api_spec` 留空。
     找出定義檔與產生指令，填入 `api_spec`（例如 `docs/swagger.json`，必須有進 git）與 `commands.api_spec`。
     使用 swag 時建議固定版本，避免每個人產生的結果不同：`go run github.com/swaggo/swag/cmd/swag@<目前版本> init -g <main.go 路徑> -o docs`。
     連續執行兩次，第二次不應該再有差異。沒有 API 定義檔就留空，並告訴使用者 API 兼容性不會被檢查。
   - `e2e`：問使用者要不要開啟。不開就設成 `false`，並略過下面兩項 e2e 檔案的調整
   - `compose.e2e.yml`：移除用不到的 MySQL、Redis、Kafka，修正 migration 指令、環境變數名稱與 port
   - `test/e2e/e2e_test.go`：健康檢查路徑
   - `.dockerignore`：確認包含 `.git`、`.claude`、`tmp/fleet`，避免把其他 worktree 打包進映像檔
   - `.worktreeinclude`：本機開發或測試需要、但沒有進 git 的檔案（例如 `.env`）列在這裡，新的 worktree 會自動複製。問過使用者再加
4. 處理被略過的檔案：
   - `.claude/settings.json` 已存在時，把範本 `${CLAUDE_PLUGIN_ROOT}/skills/init/templates/dot-claude/settings.json` 的 `permissions` 合併進去，保留原有設定。
   - 專案有自己的 git hook 管理（`core.hooksPath`、husky、lefthook）時，照 `fleetctl init` 顯示的那一行加進去，並實際確認會執行。
5. `CLAUDE.md` 不存在時，寫一份精簡的：架構、目錄用途、常用指令、慣例。存在就不要重寫，執行 `fleet:conventions` 找出漏寫或模糊的地方，請使用者確認後再補。
   沒有「共用程式在哪裡」時加上：列出共用套件的路徑與用途（錯誤處理、時間、金額、分頁、DB 交易、HTTP client、Kafka producer 等），約 10 到 20 行，不要逐一列函式。
6. 安全掃描工具會用 `go run` 下載固定版本，第一次較慢。確認能連到 Go 模組代理與 `vuln.go.dev`。連不到時，在 `.fleet/config.json` 的 `tools` 填入本機已安裝的指令，例如 `{"gitleaks": "gitleaks"}`。
   內網真的無法使用某個工具時，問過使用者再加上 `"skip_checks": ["govulncheck"]`，每個 MR 都會寫明沒有檢查這一項。
   repo 內有多個 Go 模組時，用 `"go_modules": [".", "services/x"]` 列出全部。
7. 實際執行一次 `commands.unit` 與 `commands.e2e`（有開啟時）並修到能跑。跑不起來就說明原因，不要當成完成。
8. 提醒使用者 commit 這些檔案並合併到主分支。設定以主分支的內容為準，合併前不會套用到其他分支。再並提供讓團隊共用 plugin 的指令：
   `claude plugin marketplace add <plugin repo 網址> --scope project`
   `claude plugin install fleet@ai-fleet --scope project`

產出的需求文件放在 `tmp/fleet/`，不進 git。不要把需求文件放進 `docs/`。
