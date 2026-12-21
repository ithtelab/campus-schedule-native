# TestFlight 真机测试

## 课间册 1.0（132.1）内部测试

2026-12-21 22:24（北京时间）核对。从 `master` 的 [`18da527`](https://github.com/ithtelab/campus-schedule-native/commit/18da527db99c434e674695f3c58380386e55366e) 完成[签名与上传](https://github.com/ithtelab/campus-schedule-native/actions/runs/50820103671)。Apple 返回 `VALID`，构建未过期，内部状态为 `IN_BETA_TESTING`。该构建仅分配给「本人真机测试」组，简体中文测试说明已核对。保留 117.1，未提交公开外测或 App Store 审核。

这版加入首次引导、教学周与作息校准、独立授课表和教务变更核对。仅为符合条件的未来课次提供自动换教室选项。修复了待办截止时间首次点击未展开、授课模板输入后收起键盘和跨时区显示课次日期的问题。

签名构建通过 54 组共 617 项规则测试，主应用、组件签名、共享组、隐私清单和 iCloud 权限均通过归档检查。同一源码在 [iOS 26.5](https://github.com/ithtelab/campus-schedule-native/actions/runs/50812306510) 和 [iOS 27.2](https://github.com/ithtelab/campus-schedule-native/actions/runs/50812291528) 上分别通过相同的 8 项专项交互测试。[此前 35 项全量回归](https://github.com/ithtelab/campus-schedule-native/actions/runs/50799974551)使用 `37c8020`。

按[首次使用与双身份验收](首次使用与双身份验收.md)检查覆盖升级、学校账号与变更、授课模板和双身份提醒。真实设备安装、iCloud 跨设备同步和锁屏后台刷新仍需实测。

## 课间册 1.0（117.1）内部测试

2026-12-21 01:06（北京时间）核对。已从 `master` 的 [`f0fab8b`](https://github.com/ithtelab/campus-schedule-native/commit/f0fab8b9798157ea9d9e81ce01533e36ad80e440) 完成[签名与上传](https://github.com/ithtelab/campus-schedule-native/actions/runs/50653564861)。Apple 返回 `VALID`，构建未过期，「本人真机测试」组为 `IN_BETA_TESTING`。本次仅供内部测试。

「今日」的插画铺到卡片两侧，文字和按钮保留内边距。从课表点开日期后，列表中的课程图标与标题同色，课程详情中的提醒时间和换教室信息提高了对比度。

签名构建通过 40 组共 500 项规则测试。[iOS 26.5 模拟器](https://github.com/ithtelab/campus-schedule-native/actions/runs/50648475829)通过 23 项交互测试和 42 项锁屏实时活动尺寸检查。灵动岛使用模拟容器预览。课前、课中、临时换教室、待办、放学和空课表这六种场景的深色截图中，插画与卡片齐边，左右均距屏幕边缘 15 点。

[iOS 27.2 专项](https://github.com/ithtelab/campus-schedule-native/actions/runs/50648547417)首轮通过了 13 项中的 12 项。待办截止时间已在录屏中展开，测试等待开关状态时超时。随后只调整了界面测试的等待方式，App 和组件源码未变。[复测](https://github.com/ithtelab/campus-schedule-native/actions/runs/50651712592)通过 4 项，涵盖课程待办、考试提醒、新建学期和智能组件跳转。两次验证使用的都是 iPhone 17 模拟器。

[116.1](https://github.com/ithtelab/campus-schedule-native/actions/runs/50651831740) 在 GitHub 排队时已经取消，没有开始签名或上传。请核对 TestFlight 中的构建号为 117.1。

可在 TestFlight 直接覆盖安装，保留现有课表。真机显示、系统组件刷新和后台行为按[真机内测清单](真机内测清单.md)核对。

## 课间册 1.0（115.1）内部测试

2026-12-21 00:00（北京时间）核对。由 [`db01b85`](https://github.com/ithtelab/campus-schedule-native/commit/db01b852f78527ce8437d8ccf55f03b21e2c95f0) 完成[签名与上传](https://github.com/ithtelab/campus-schedule-native/actions/runs/50646700599)。Apple 确认构建有效、未过期，已在「本人真机测试」组开启内测。没有提交外测或正式上架审核。

浅色模式下，课表、当天安排和课程详情使用浅底深字。当前课程用描边突出。深色时保留深灰卡片和浅色文字，为插画单独提亮纸面。设置和今日的人物也放大了。删除前会列出课程名、影响范围和明确的取消操作。

本次签名构建通过 500 项规则测试。[模拟器截图](https://github.com/ithtelab/campus-schedule-native/actions/runs/50645475963)包含 71 张界面和 42 项锁屏实时活动尺寸检查。

## 课间册 1.0（114.1）内部测试

2026-12-20 22:50（北京时间）核对。源代码为 `master` 的 [`4971075`](https://github.com/ithtelab/campus-schedule-native/commit/4971075eebe7ddb25ca1663b0240e5dfbee9f1ac)。[签名与上传](https://github.com/ithtelab/campus-schedule-native/actions/runs/50638511465)成功。Apple 返回 `VALID`、未过期，已关联「本人真机测试」组，内部状态为 `IN_BETA_TESTING`。外部状态为 `READY_FOR_BETA_SUBMISSION`，本次没有提交外测或正式上架审核。

这版更换了周课表、课程详情和设置首页。单次调课可保留导入时已有的冲突，不能新增或扩大冲突。锁屏上的课程信息统一在「设置 → 提醒与实时活动」开启。设置里的试发通知和详情页的旧启动按钮已移除。

签名任务中，40 个测试套件共 500 项核心测试通过。真机归档通过了主应用和组件的版本、签名、共享组和隐私清单检查。另已核对 iCloud 权限、离线隐私政策、模拟器样例隔离和旧测试通知文案。

在已加入内部测试的 iPhone 上打开 TestFlight → 课间册 → 更新，核对 114.1。已有个人课表时请保留原 App 并覆盖安装。实际安装、跨设备同步和后台活动收起仍需按[真机内测清单](真机内测清单.md)验证。

## 历史记录 · 1.0（113.1）

2026-12-20 从 `master` 提交 `04351ad` 完成[归档、签名与上传](https://github.com/ithtelab/campus-schedule-native/actions/runs/50630340908)。Apple 处理状态为 `VALID`，构建未过期。「本人真机测试」已关联 113.1，内部状态为 `IN_BETA_TESTING`。本次没有提交公开 Beta 审核或正式发布，外部状态为 `READY_FOR_BETA_SUBMISSION`。

在已有内部资格的 iPhone 上打开 TestFlight → 课间册 → 更新，核对构建号 113.1。已安装旧版时请保留原 App 以检查数据迁移。组内资格不能证明新版本已成功安装。按[真机内测清单](真机内测清单.md)核对桌面、锁屏和灵动岛。

## 历史记录 · 15.1 首次邀请

2026-10-31 19:08 起对新 App `6829142615` 重新核查：15.1（`f53c1084-6f2a-4ce0-a1cd-bfb0eb161567`）VALID、未过期、内部 IN_BETA_TESTING，已关联本人组；测试者为 INVITED。用户明确反馈收不到邀请，已仅向现有账号持有人重发一次，Apple 于 19:11:34 受理，邮件实际送达、接受与安装待确认。

新 App 无外测组、无已通过审核的外测构建；旧链接 `UgcSXDXP` 属于退役的旧 App，不能供新 App 下载。本次没有提交新的外测审核。详见 [本轮邀请排查](TestFlight-课间册-邀请排查.md)。下文是历史排查，不代表当前新 App 仍未上传。

## 历史记录 · 旧 App 退役与重建

用户随后明确要求“全部删除，重新建，我自己传”。旧 App `6828962951` 的 6.1、7.1 已设为过期，4.1、5.1 本已过期；两个旧测试组与公开链接、旧主应用和组件的 18 份描述文件已删除并验证。用户接着在苹果网页移除旧 App，截图显示列表“无 App”。这不等于 Apple 抹掉全部上传历史，旧 bundle ID 仍不能复用。

工程和新注册 App IDs 已改用 `com.ithtelab.campustimetable` 与 `.widgets`，App Group 为 `group.com.ithtelab.campustimetable`，版本 0.1.0；新共享组关联和 App Store Connect 条目待网页创建，后续由用户自行上传。账号级证书、密钥与现有功能代码保留。具体步骤见 [重新建立 Apple 应用](重新建立Apple应用.md)。以下均为旧记录。

## 最新尝试：0.1.1（7.1）已上传，外测仍未受理

2026-10-31 按用户要求从 `0.1.0` 升为 `0.1.1`，并更换构建号为 `7.1`。上传源码 `6945d6860ac6e2d67c2172bcd0d27763918c265f`，[签名上传任务 41172750404](https://github.com/ithtelab/campus-schedule-native/actions/runs/41172750404) 成功。主应用和组件包内版本均为 0.1.1，签名、描述文件、App Group 和归档/上传检查通过，28 项规则测试通过。对比 4.1 与 6.1 的 workflow 和发布脚本没有差异。

新构建 ID `ddcc9625-a6bc-4138-871f-cec1abd870c4`，Apple 处理 VALID，expired=false，内部 IN_BETA_TESTING，本人测试组已关联；当前测试者状态 INVITED，**手机能否安装 7.1 尚未得到反馈，不能称已解决安装**。上传凭证位于 `.tool-cache/preview/testflight-0-1-1/build/testflight-upload.json`。

用户提供 0.1.1 外测提交向导报错截图后，又明确授权更新演示版说明并实际提交一次外测审核。已更新 Beta 描述、审核备注，保留现有联系人与反馈邮箱，测试说明非空。北京时间 13:37:22，`POST /v1/betaAppReviewSubmissions` 仍返回通用 HTTP 422 ENTITY_UNPROCESSABLE，错误 ID `8ace89c8-5d1e-4aa4-89a8-30656aa0a7b2`，请求追踪 `UNCHDTZWUV4XPH4S3GRDOHTJBI`，未成功进入审核。没有返回 BETA_CONTRACT_MISSING 或具体字段错误；根因未确认。

完整新响应在 `.tool-cache/apple/beta-review-error.json`，拟交 Apple 的材料见 [0.1.1 分发故障报告](Apple-TestFlight-0.1.1-分发故障报告.md)。尚未向 Apple Support / Feedback Assistant 发送工单。更换版本号未解除外测阻塞，不把 6.1 的安装失败直接推断为 7.1 也安装失败。

## 最新上传内部版本：0.1.0（6.1），实际安装失败待排查

用户随后提供 iPhone 截图：6.1 可见、有安装按钮，但点击提示“所请求的 App 不可用或者不存在”，切换网络仍失败。只读检查确认版本未过期、组内构建和本人权限均存在；不能再把 API 的 IN_BETA_TESTING 写成“已可实际安装”。当前根因未确定，记录及可提交 Apple 的材料见 [6.1 安装故障](TestFlight-6.1-安装故障.md)。

2026-10-31，按用户要求上传本轮修复后的演示版。源码 `b5c56b89885d619d96fbd7d57bda12731a699f3b`，签名上传任务 [41169998165](https://github.com/ithtelab/campus-schedule-native/actions/runs/41169998165) 成功，主应用与组件的描述文件、共享组、包内元数据和代码签名检查通过，实际返回 `ARCHIVE SUCCEEDED`、`Upload succeeded`、`EXPORT SUCCEEDED`。

Apple 已读回确认：build `6.1`，构建 ID `b57b164c-cbb6-45b2-befa-9ced382ba235`，处理 `VALID`，`expired=false`，内部状态 `IN_BETA_TESTING`。已关联“本人真机测试”组，账号持有人已有测试资格；组内 `INSTALLED` 是测试者既有状态，不代表已安装本次 6.1。有效期至北京时间 2027-01-29 12:51:22。

手机 TestFlight → 校园课表 → 更新，核对 `0.1.0 (6.1)`。本轮仅本人内部测试，未提交新的外测审核。内测说明来自 [6.1 测试说明](TestFlight-6.1-测试说明.md)，准确描述演示会话、切周、纸篓和未完成的后台自动结束。上传凭证位于 `.tool-cache/preview/testflight-6-1/build/testflight-upload.json`，处理及内部测试资格凭证位于 `.tool-cache/apple/testflight-ready.json`。

下文 4.1、5.1 及外测排查为历史记录，不能据其判断当前 6.1 是否可安装。4.1 由用户手动设为过期；6.1 当前未过期。

## 之前的发布记录

用户后续确认：4.1 是本人手动设为过期，原因已明确；此前“触发来源不明”的调查记录仅保留历史上下文。当前用户暂停外测排查，先修首轮真机反馈，见《首轮真机反馈修复》。

2026-10-31 状态变更：4.1 已被提前标记为 EXPIRED，当前不可安装。Apple 返回失效时间为北京时间 03:13:44，包处理仍为 VALID，原 Beta 审核记录已不可查询。用户确认未操作停止测试；现有发布脚本未执行 expired=true，触发来源未能从 Apple API 确定，不归因于用户或审核拒绝。尝试 expired=false 被 Apple 409 拒绝（不允许恢复已失效构建），将重新上传替代构建。下文首次发布成功状态为历史记录。

替代版本 `0.1.0 (5.1)` 已由 [上传任务 41164506639](https://github.com/ithtelab/campus-schedule-native/actions/runs/41164506639) 成功签名上传，源码 `8a86b48`。Apple 最终确认 VALID、expired=false、内部状态 IN_BETA_TESTING，正常到期日为北京时间 2027-01-29 11:31:13。已重新关联本人内部测试组，可通过现有内测资格更新。构建 ID 为 `679a3052-bd18-4b15-9aa6-cb9745ef4ec1`。

同一公开外测组已关联 5.1，原链接仍启用、限额 100 人。但 Beta 提审连续返回 Apple 422 `ENTITY_UNPROCESSABLE: Please try again later.`，间隔后重试仍未受理；5.1 外部状态为 READY_FOR_BETA_SUBMISSION，审核记录为空。不得称已重新排队或外部用户可安装。此问题不影响已恢复的本人内部测试。

继续排查发现：Apple 已存在 5.1 的 zh-Hans 测试说明条目，但 whatsNew 为空。原脚本只判断条目存在，漏检内容，现已修正为空时补写，保留用户已填写的非空说明；读回确认 81 字。提交前也增加非空检查。补齐后仍返回相同 422，因此不能断言该缺项就是所有失败的原因。主语言、Beta 描述/反馈邮箱、审核联系人字段均有值；旧 4.1 和新 5.1 的直接审核资源查询均为 404，未查到可取消的旧队列。

已请求用户通过登录的 App Store Connect 网页点一次提交以供审核，以取得网页具体提示或完成提审。当前辅助工具无法访问该登录网页弹窗；在实际确认 WAITING_FOR_REVIEW 前继续记录为“准备提交”。

用户实际截图确认构建详情页和外部组构建列表均无提交按钮。核对 Apple 官方外测文档，提交动作位于 Add Builds → What to Test 向导末步。因此只撤销 5.1 与“公开外部测试”组的未提交关联，让用户从组内蓝色 ＋ 重新添加并完成网页向导。移除后已读回确认关联解除，5.1 仍 expired=false、内部 IN_BETA_TESTING；未停止测试、未删除构建。当前外测关联待网页重新添加，不能沿用之前“已关联”的状态。该措施用于取得网页提审入口，不保证可解决 Apple 422。

后续已恢复 5.1 外测关联，并保存 Apple 完整错误响应；无 source/meta 或关联错误，仍仅返回通用 422。当前不是等待审核，而是尚未成功提交。具体调查记录和可交给 Apple 支持的说明见《TestFlight外测提审故障》。不再让用户反复换页寻找未显示的按钮，也不未经证据认定是账号协议、用户操作或 Apple 后端故障。

此次补充 `expired` / `expirationDate` 状态输出和 `audit-build` 只读诊断；测试分配、外测提审及处理检查现同时排除 expired=true，防止将处理结果 VALID 误认为可测试。

用户于 2026-10-31 明确要求上传 TestFlight 供本人真机测试。上传测试包不等于发布 App Store 正式版。

## 本项目标识

- 主应用：`com.ithtelab.campusschedule`
- 组件扩展：`com.ithtelab.campusschedule.widgets`
- 共享数据组：`group.com.ithtelab.campusschedule`
- 开发团队：`RA59Z5Z78P`
- App Store Connect Apple ID：`6828962951`
- [App Store Connect 测试页](https://appstoreconnect.apple.com/apps/6828962951/testflight/ios)

首次发布时应用名称待定；用户现已确定产品名称为“课表”，手机显示与新 App Store Connect 名称均使用“课表”。当前使用可替换的黑白日历测试图标。应用标识首次上传后应保持稳定，避免破坏安装更新与本地数据连续性；本次按用户明确要求退役旧应用后使用新标识重建。

`app.json` 保存应用及共享组标识。生成器同步两个 target 的构建设置；Info.plist 和 entitlements 引用同一构建变量，运行时从实际 bundle 获取共享组，截图脚本读取相同配置，避免多处手工修改。

## 云端流程

私有仓库 `ithtelab/campus-schedule-native` 的 `.github/workflows/testflight.yml` 仅手动触发。

1. `validate`：生成工程、静态检查、24 项共享规则测试、iOS 真机架构的未签名编译。通过也不能直接安装。
2. `upload`：同样先执行测试；使用分发证书，为主应用和组件申请 App Store 描述文件；检查团队、应用 ID、共享组、非开发分发类型；导入临时钥匙串，手动签名 archive，验证代码签名，通过 Xcode 上传 App Store Connect。
3. 上传成功后保存 `testflight-upload.json`，记录源码、版本与 build。状态是 `UPLOADED_AWAITING_APPLE_PROCESSING`，不是已经可安装。
4. 等待 Apple 处理完成，在内部测试组中添加用户自己的账号并选择该 build，再检查 TestFlight 安装权限。

每次运行的 build 取 `GitHub run number.run attempt`，主应用与扩展一致。并发发布串行，不中断正在上传的任务。这里只上传测试构建，不提交正式版审核或创建外部公开测试链接。

## 凭据

团队 API Key 已经 Apple API 实际认证；本地生成一份本项目的 Apple Distribution 证书并复用，不自动撤销其他证书。证书、私钥和密码均在忽略目录 `.tool-cache/apple/`，不提交 Git。

GitHub 发布需要以下 Actions Secrets：

| 名称 | 内容 |
| --- | --- |
| APPLE_API_KEY_ID / APPLE_API_ISSUER_ID | API 密钥标识 |
| APPLE_API_PRIVATE_KEY | 团队 API 私钥 |
| APPLE_TEAM_ID | 开发团队 |
| APPLE_CERTIFICATE_ID | 已创建的分发证书 ID |
| APPLE_DISTRIBUTION_P12 | 包含签名私钥的证书包，Base64 只用于传输 |
| APPLE_DISTRIBUTION_PASSWORD | 证书包保护密码 |

`scripts/apple-connect.mjs secrets` 通过标准输入提交到该仓库的 Secrets，不在命令行参数、聊天或构建产物中打印秘密。首次存储曾被自动审批拒绝；用户随后明确同意将这批凭据存入该私有仓库并继续上传，七项 Secrets 已实际存储。此授权用于本项目签名上传。

云端在 runner 临时目录使用凭据，结束时删除临时钥匙串及私钥文件；产物只保留普通构建日志和上传状态，不打包凭据目录。

## Apple 网页首次设置

API 已注册两个 App ID 并开启 App Groups。用户在 Apple Developer 网站创建共享组后，还必须分别进入两个 App ID 的 App Groups → Configure，选中共享组，Continue/Save。仅勾选能力而未关联组，描述文件会包含空的 application-groups 数组，发布脚本会拒绝打包。

App Store Connect 的应用记录已实际查询到。新 App 记录由用户在网页创建，遵循 [Apple 的创建流程](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/)。

团队 API 密钥和权限说明参照 [Apple 官方 API 指南](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api/)。隐私清单按实际 UserDefaults 本机/同一 App Group 用途声明 `CA92.1`、`1C8F.1`，参见 [Apple 的 Required Reason API 说明](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons)。

## 当前状态及真机范围

发布配置和标识已准备。[真机架构验证 41094352914](https://github.com/ithtelab/campus-schedule-native/actions/runs/41094352914) 已实际通过共享规则测试与 iOS device 编译。

用户创建共享组并保存关联后，重新申请的主应用与组件描述文件已在本地解码，均确认包含 `group.com.ithtelab.campusschedule`。

已完成的首次签名上传：

| 项目 | 实际结果 |
| --- | --- |
| 版本 / build | `0.1.0 (4.1)` |
| 源码 | `8e618aae41729a2f507f8f5bfb66dd23394442d3` |
| [上传任务 41096792817](https://github.com/ithtelab/campus-schedule-native/actions/runs/41096792817) | SUCCESS |
| Swift Testing | 24 项 / 4 个 suite 通过 |
| App Store 描述文件 | 主应用与组件的团队、标识、共享组均通过 |
| 签名归档 | `ARCHIVE SUCCEEDED`，codesign 验证通过 |
| 实际包检查 | 两个 bundle 的显示名称、版本、隐私清单、签名共享组通过 |
| Xcode 上传 | `Upload succeeded`、`EXPORT SUCCEEDED` |
| [同源码 UI 回归 41096767805](https://github.com/ithtelab/campus-schedule-native/actions/runs/41096767805) | SUCCESS，模拟器截图、人物联动、吸顶及本地重启验证 |
| Apple 处理结果 | `4.1` 为 `VALID` |
| 内部测试状态 | `IN_BETA_TESTING` |
| 内部测试资格 | 已将唯一账户持有人加入“本人真机测试”，邀请为 `INVITED` |
| 分享范围 | 内部组，公开链接关闭；未邀请其他成员 |

上传凭证为本机 `.tool-cache/preview/testflight-first-upload/build/testflight-upload.json`，内测配置凭证为 `.tool-cache/apple/testflight-ready.json`。Apple 已允许内部测试，但尚未收到用户已安装的反馈，不能说真机验收已通过。

`scripts/apple-connect.mjs watch-internal 4.1` 持续查询 Apple 处理结果，只有明确 `VALID` 才将指定 build 分配到内部组，并只添加团队唯一 `ACCOUNT_HOLDER`。如果持有人不能唯一确定则停止，不批量添加团队成员。已为该 build 写入简体中文测试说明，明确首次空课表、学校导入未完成及灵动岛后台行为限制。

手机端安装：安装 Apple TestFlight，使用开发者账号对应的 iCloud 邮箱查看 Apple 内测邀请，点 View in TestFlight 后安装 `0.1.0 (4.1)`。邀请生成不等于已确认邮件送达或用户接受；若未收到邮件，先检查垃圾邮件，再核对该测试者状态。

发布过程中修正了两个实际问题：首次任务 `41095478801` 的 PKCS#12 导入格式；随后任务 `41096034614` 在签名归档成功后被 Apple 拒绝组件缺少 `CFBundleDisplayName`。采用同一证书的兼容编码并补充组件显示名称后，任务 `41096792817` 通过，未撤销其他证书。

真机启动从个人空课表开始，不自动导入演示课程。可手工添加课程验证人物状态、通知、桌面/锁屏组件、数据保存和深浅色。学校导入尚未实现，灵动岛完整后台自动结束与衔接仍是已记录的未完成项。

## 外部公开测试（2026-10-31）

用户随后明确要求增加外部测试，并选择公开邀请链接。已复用 `0.1.0 (4.1)`，其 audience 为 `APP_STORE_ELIGIBLE`，不需要重新编译。

- 已创建“公开外部测试”组并关联 build 4.1。
- 用户提供审核联系电话并同意将账号邮箱作为公开测试反馈邮箱。电话只提交给 Apple 审核；联系方式不提交 Git，发布辅助配置位于忽略目录。
- 已保存简体中文 Beta 描述、无须登录/无需演示账号的说明、准确的现有功能及未完成项说明。
- 已提交 Beta App Review，submission ID `33e0232a-63d1-4812-9be6-6da119e9994e`；Apple 返回 `WAITING_FOR_REVIEW`，build 外部状态为 `WAITING_FOR_BETA_REVIEW`。
- 公开链接已由 Apple 生成并启用：[加入外部测试](https://testflight.apple.com/join/UgcSXDXP)，限额 100 人。

当前是等待审核，不能把“链接已生成”写成“外部测试者已可安装”。苹果审核通过后才可供外部测试安装；不承诺审核通过或具体完成时间。现有本人内部测试继续可用。

外测操作由 `prepare-external`、`configure-external`、`submit-external`、`external-link` 和 `external-status` 辅助命令完成，均已实际调用并核对 Apple 返回值。本次只修改发布辅助脚本和记录；验证为 Node 语法检查及真实 Apple API 操作，不把这些操作当作新的 iOS 编译验收。
