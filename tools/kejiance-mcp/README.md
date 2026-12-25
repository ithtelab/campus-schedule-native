# 课间册 · 电脑助手

需要 Node.js 22 或 24 和支持 stdio 的 MCP 客户端。把同目录的 `server.mjs`、`access.mjs` 和 `json.mjs` 放在一起，不用装 npm 包。电脑助手不启动网络服务。所选 AI 客户端可能会将工具结果发给云端模型，请只使用你信任的客户端。

## 先试用

在解压后的工具包文件夹打开终端，运行一次自检。看到「自检通过」就可以连接电脑端 AI 客户端。无需手机授权，自检不读取个人设置或生成文件。

~~~sh
node verify.mjs
~~~

在 MCP 客户端里选择本地 stdio，命令填 `node`，参数逐项填写脚本的绝对路径和所需选项。以下命令展示参数顺序，请换成你的实际路径。直接在终端启动后，程序会等待客户端发送请求。

~~~sh
node "/本地目录/kejiance-mcp/server.mjs" --demo
~~~

可以请助手「把周课表改成七天，课前提前十五分钟，给我看改动」。演示模式只返回内存中的建议，不读手机文件，也不生成可应用的建议。去掉 `--demo`，无需授权即可获取学生、教师两种空白模板。

## 在手机上确认

1. 在课间册「设置 → AI 助手 → 电脑助手」选择「显示设置」或「提醒时间」。如需调整设置，打开「允许提出修改」。点「开启 30 分钟」，再点「导出授权文件」。保持这页打开。
2. 将授权文件转到自己的电脑，保存在本地私人文件夹里。在客户端中用下面的参数重启服务。只读授权请省略 `--out` 及其后的文件名。
3. 请助手一次提出所有需要的修改。使用 `--out` 时，将生成的建议文件传回手机，在同一页点「选择建议文件」。文件必须是新的，已有文件不会被覆盖。
4. 不指定 `--out` 时，助手会收到带会话编号的完整 JSON。只复制这段 JSON，在手机点「粘贴建议 JSON」，或将它另存为 UTF-8 编码的 `.json` 文件后导入。
5. 在「核对修改建议」中检查新旧值，确认后才会生效。使用完毕关闭电脑端服务，删除导出的副本和建议文件。

~~~sh
node "/本地目录/kejiance-mcp/server.mjs" --session "/私人文件夹/课间册-MCP授权.json" --out "/私人文件夹/建议.json"
~~~

授权文件是导出当时的设置快照。手机上结束授权会阻止应用旧建议，已复制到电脑的文件不会被手机远程删除。电脑端会在读取或生成建议前重新检查原文件和有效期。文件缺失、内容改变或过期后，旧进程只能提供空白模板。需要继续使用设置时，请从手机重新导出并重启服务。

## 可以做什么

| 工具 | 参数 | 结果 |
| --- | --- | --- |
| `get_template` | `{"role":"student"}` 或 `{"role":"teacher"}` | 空白 TSV、CSV 表头及填表说明。可复制 TSV 表头到 Excel，再填写并导入。 |
| `read_settings` | `{}` | 只返回授权的设置组。没有设置授权时不提供此工具。 |
| `propose_settings` | 例如 `{"weekDays":7,"reminderMinutes":15}` | 只返回与快照不同的字段。只读、未授权或过期时不提供此工具。 |

| 组别 | 允许的字段和值 |
| --- | --- |
| 显示设置 | `appearance` 可选 system、light、dark。`weekDays` 可选 5、7。`weekLayout` 可选 grid、list。`courseColors` 可选 true、false。 |
| 提醒时间 | `reminderMinutes` 可选 5、10、15、30。`endReminderMinutes` 可选 0、1、3、5。0 表示下课时。两项都只调整提前分钟数，提醒开关保持原样。 |

服务不会从电脑查找课程、账号或登录凭证。输入仅使用启动时指定的本地 JSON 文件，最大 8 KiB。每行请求最大 64 KiB。除明确指定的 `--out` 文件外，服务不会写入文件。授权文件和输出文件不支持符号链接，授权文件也不支持硬链接。

## 开发验证

在仓库根目录运行以下命令。测试会在临时目录生成虚构授权，启动真实子进程校验协议、过期、权限、提案格式和文件保护。

~~~sh
node --test tools/kejiance-mcp/server.test.mjs
~~~

服务按 [MCP stdio 传输规则](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio) 使用 UTF-8 和换行符分帧。兼容 [2025-11-25 初始化流程](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle) 及 2025-06-18、2025-03-26 的工具调用方式。新版客户端可按 [2026-07-28 版本规则](https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning) 携带请求元数据，调用 [server/discover](https://modelcontextprotocol.io/specification/2026-07-28/server/discover) 或直接使用工具。
