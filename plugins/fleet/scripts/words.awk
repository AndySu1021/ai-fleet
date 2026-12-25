# 把 shell 指令拆成一個個簡單指令。每行一個，字之間用 \037 分隔，引號與跳脫已處理。
# 重新導向輸出成「>」加上目標。$( ) 與 ` ` 裡的指令也會各自輸出。
# 引號與 $( ) 裡的換行以 \035 表示，再次展開時由呼叫端還原。
# 只用來判斷要不要攔下，不求完整支援所有語法。以 LC_ALL=C 執行。
function put(c) { if (c == "\n") c = "\035"; word = word c; has = 1 }
function endword() { if (has) { line = line (line == "" ? "" : "\037") word; if (heredoc == 1) { delim[++nd] = word; heredoc = 0 } } word = ""; has = 0 }
function endcmd() { endword(); if (line != "") print line; line = "" }
{ src = src $0 "\n" }
END {
  n = length(src); i = 1
  while (i <= n) {
    c = substr(src, i, 1); d = substr(src, i + 1, 1)
    if (q == "'") { if (c == "'") q = ""; else put(c); i++; continue }
    if (c == "\\") { if (d == "\n") { i += 2; continue } put(d); i += 2; continue }
    if (c == "`" || (c == "$" && d == "(")) {
      # 取出內層指令另外處理；外層視為一個字的一部分
      if (c == "`") { j = i + 1; while (j <= n && substr(src, j, 1) != "`") j++; inner[++ni] = substr(src, i + 1, j - i - 1); i = j + 1 }
      else { depth = 1; j = i + 2; while (j <= n && depth > 0) { e = substr(src, j, 1); if (e == "(") depth++; else if (e == ")") depth--; j++ } inner[++ni] = substr(src, i + 2, j - i - 3); i = j }
      put("$SUB"); continue
    }
    if (q == "\"") { if (c == "\"") q = ""; else put(c); i++; continue }
    if (c == "'" || c == "\"") { q = c; has = 1; i++; continue }
    if (c == "#" && !has) { while (i <= n && substr(src, i, 1) != "\n") i++; continue }
    if (c == "<" && d == "<" && substr(src, i + 2, 1) != "<") { endword(); i += 2; if (substr(src, i, 1) == "-") i++; heredoc = 1; continue }
    if (c == ">") { if (word ~ /^[0-9]$/) { word = ""; has = 0 } endword(); i++; if (substr(src, i, 1) == ">" || substr(src, i, 1) == "|") i++; if (substr(src, i, 1) == "&") { i++; continue } put(">"); endword(); continue }
    if (c == "\n") {
      endcmd(); i++
      for (k = 1; k <= nd; k++) {
        while (i <= n) { j = index(substr(src, i), "\n"); if (j == 0) j = n - i + 2; l = substr(src, i, j - 1); i += j; t = l; sub(/^\t+/, "", t); if (t == delim[k]) break }
      }
      nd = 0; continue
    }
    if (c == ";" || c == "|" || c == "&" || c == "(" || c == ")") { endcmd(); i++; continue }
    if ((c == "{" || c == "}") && !has && (d == " " || d == "\n" || d == ";")) { endcmd(); i++; continue }
    if (c == " " || c == "\t") { endword(); i++; continue }
    put(c); i++
  }
  endcmd()
  for (k = 1; k <= ni; k++) { gsub(/\n/, "\035", inner[k]); print "\036" inner[k] }
}
