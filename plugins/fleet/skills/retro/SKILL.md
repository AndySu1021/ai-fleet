---
description: 回顧一個需求的插手與退回紀錄，提出規則、測試或決策的修改，另開 MR 給使用者核准。
argument-hint: "[PROJ-123，可省略]"
---

# Retro

目標是讓同樣的事下次不需要使用者插手。需求：$ARGUMENTS（空白就用目前的需求；有給編號就先執行 `fleetctl use <編號>`）

## 1. 收集
- `interventions.md` 中未處理的紀錄
- `state.json` 的 `bounce_log`
- 標題是「慣例缺口：」的紀錄，照 `fleet:conventions` 的方式擬出 `CLAUDE.md` 的修改
- MR 上的人工留言：`glab mr view <編號> --comments`

## 2. 每件事問：為什麼得由人發現？哪一關該抓到？
需求是 bug 時，另外找出引入問題的 commit，回答：當初的規格、測試、審核，哪一關本來可以抓到？重點是補上那一關，不是檢討個人。

選約束力最強、又做得到的方式：

| 性質 | 放在 |
|---|---|
| 能用程式檢查 | 測試、lint。產品 repo 的檔案不在這次改，列成待辦交給使用者決定要不要開新需求 |
| 某個角色的做法 | `.fleet/rules/<lead、planner、rd、qa、reviewer>.md` |
| 產品或技術的決定 | `.fleet/decisions/<日期>-<短名>.md` |
| 名詞、縮寫、欄位的意思，且沒有適合寫註解的位置 | `CLAUDE.md` 的名詞表，一行一個：名稱、意思、出現在哪裡。只和某個服務有關就寫在該目錄的 `CLAUDE.md` |
| 全專案的事實、慣例或指令 | `CLAUDE.md`。只和某個服務有關就寫在該目錄的 `CLAUDE.md` |
| 所有專案都適用 | 擬出對 fleet plugin repo 的修改內容，交給使用者 |
| 只適用這次 | 標為已處理，不新增規則 |

- 規則要寫明觸發情境、要做什麼、原因與來源編號。
- 先搜尋既有規則。重複就合併，矛盾就請使用者選，過時就刪除。
- 同樣的事第二次發生，代表文字規則沒用，要改成測試或檢查。
- PM 常漏寫的資訊，另外建議使用者加進 Jira 開票範本。

## 3. 提案
先用一則訊息列出建議，等使用者同意或修改，再動手。

## 4. 套用
1. 先切換分支（下一步的指令），再新增 `.fleet/retro/<日期>-<需求>.md`：插手次數、退回次數、原因、採取的做法。
2. 執行 `git fetch origin` 與 `git switch -c fleet-retro/<需求> --no-track <fleetctl status 顯示的基準分支>`，只能改 `.fleet/rules/`、`.fleet/decisions/`、`.fleet/retro/` 與 `CLAUDE.md`，commit、push 後開 MR（`--target-branch` 用同一個分支）。
3. 切回原本的分支，把插手紀錄改為「- 狀態：已處理」，執行 `fleetctl done`。

規則由使用者合併 MR 後才生效。
`.fleet/retro/` 每累積約 10 份，就順便看趨勢，並整理一次規則。插手變少但事後 bug 變多，代表只是問得少了，要告訴使用者。
