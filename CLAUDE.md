# CLAUDE.md

這個 repo 是 Claude Code plugin 的發布來源：marketplace 名稱是 `ai-fleet`，裡面的 plugin 是 `fleet`。
它提供從需求到 GitLab MR 的開發流程，給不同的 Go 後端專案使用。

## 改完要跑什麼

依改動範圍決定，**不要全部都跑**：

| 改了什麼 | 要執行 |
|---|---|
| 只改下一列以外的 `.md` 文字（README、agents、skills） | `claude plugin validate ./plugins/fleet` |
| `bin/`、`scripts/`、`hooks/`、`tools/`、`skills/init/templates/`、`skills/start/templates/`、`skills/diagnose/template.md`、`skills/spec/template.md` | 上面那個；發版前再跑 `tests/run.sh` |
| `tools/fleetcheck/` | 再加上 `cd plugins/fleet/tools/fleetcheck && go vet . && go test .` |

`tests/run.sh` 約 6 分鐘，改到一半不必每次跑；發版（提高版本號）前，只要這次改到表中第二列的檔案，就一定要跑一次。

以下兩個**只有使用者要求時才執行**：

- `tests/mutate.sh`：逐一弄壞每道檢查，確認測試抓得到，約 1 小時。只想跑相關的幾項時，加上名稱的一部分，例如 `tests/mutate.sh 退回上限`。
- `tests/real-tools.sh`：用真正的掃描工具，需要網路，第一次要下載。

測試超過預期時間的兩倍還沒結束，就停下來回報目前的輸出，不要一直等或重跑。

## 目錄

| 位置 | 內容 |
|---|---|
| `.claude-plugin/marketplace.json` | marketplace 定義 |
| `plugins/fleet/.claude-plugin/plugin.json` | plugin 名稱與版本 |
| `plugins/fleet/agents/` | 五個角色：lead、planner、rd、qa、reviewer |
| `plugins/fleet/skills/` | 各階段的做法，以及給專案與需求使用的範本 |
| `plugins/fleet/bin/fleetctl` | 流程狀態與所有檢查，角色只能透過它更新狀態 |
| `plugins/fleet/scripts/` | hook 腳本與共用函式（`lib.sh`、`security.sh`） |
| `plugins/fleet/hooks/hooks.json` | 哪個事件執行哪個腳本 |
| `plugins/fleet/tools/fleetcheck/` | Go 寫的檢查工具：API 與 migration 兼容性、登入標示、新增的函式 |
| `tests/` | 測試，不會隨 plugin 安裝 |

## 修改原則

- **不寫任何專案的專屬內容**，例如公司名稱、票號前綴、環境名稱、目錄結構。專案的事實放在該專案的 `CLAUDE.md` 或 `.fleet/config.json`；需要因專案而異的行為，做成設定並維持原本的預設值。
- 只改使用者要求的部分，不順手改寫其他文字。
- 文字用繁體中文、簡短、寫出具體動作。同一件事只寫在一個地方，其他地方用引用。
- 文字規則 AI 可能不遵守。必須保證的事要寫成程式檢查，不要只加在角色說明裡。
- 改了指令名稱、設定名稱、檔案格式或回報格式時，搜尋整個 repo，把 agents、skills、README、範本與測試一起改。

有些文字會被程式解析，改動前先看 `scripts/lib.sh` 與 `bin/fleetctl` 怎麼讀：

- `questions.md` 的 `- [ ] Q1 [擋開工][業務] 問題`
- `interventions.md` 的 `## ` 標題與 `- 狀態：已處理`
- `review.md` 的 `結論：PASS` 與 `SEC-1` 到 `SEC-10` 表格
- `spec.md` 的 `AC-1` 與 `<!-- 必填 -->`
- 角色回報第一行的 `DONE`、`PASS`、`FAIL`、`CHANGES`、`BLOCKED`

## 改程式時

- 要能在 macOS 內建的 bash 3.2 執行：不用 `declare -A`、`mapfile`、`${x^^}`；也不要用只有 GNU 才有的 `sed`、`date`、`stat` 參數。
- 變數後面緊接中文字時寫成 `${var}`，不可以寫 `$var`，否則 bash 3.2 會出錯。
- 檢查無法執行、讀不到檔案或輸出不完整時，一律當成**沒通過**，不能當成沒有問題。
- 函式放在 `if`、`||`、`&&` 裡呼叫時，`set -e` 不會生效，要自己處理錯誤。
- 重要判斷不要用 `<<<` 或 `<<` 傳資料，它們會寫暫存檔，磁碟滿時會讀到空內容。改用 `< <(…)` 或管線。
- 路徑可能包含空白，用 `while IFS= read -r` 逐行處理。
- 不要用變數組成 `rm -rf` 的路徑。
- 新增或修改「不可以改掉的界線」的檢查時，`tests/run.sh` 要有兩種測試：正常會通過，以及「只缺這一項就會被擋下」。其他檢查等流程穩定再補。
- 目前不用在 `tests/mutate.sh` 新增項目，穩定版或多人一起維護時再恢復。
- 不確定要不要保留的關卡，先在實際需求上試用；沒用就連測試一起刪。

## 不可以改掉的界線

- AI 不能合併 MR，也不能 push 到受保護的分支。
- 規格核准、兼容性例外、安全例外、略過重現、歸零退回次數，都必須由使用者在確認視窗同意。
- 設定與規則以基準分支上的內容為準，不能讀需求分支裡的版本。

## 發布

1. 提高 `plugins/fleet/.claude-plugin/plugin.json` 的 `version`。沒改版本號，其他人收不到更新。
2. 專案需要跟著調整時，在 README 的「更新」一節寫明步驟。
3. 開 MR 合併到 `main`，說明改了什麼、專案是否需要執行 `fleetctl init`。

不要自己 commit、push 或打 tag，除非使用者要求。
