# Windows → GitHub macOS 原生验证

工程仓库 [ithtelab/campus-schedule-native](https://github.com/ithtelab/campus-schedule-native) 使用 `master` 作为默认分支。验证只使用模拟器样例，不在日志、截图或附件中放入个人课表、账号和凭证。

## 使用方式

在 GitHub Actions 中手动运行 [Native iOS UI validation](https://github.com/ithtelab/campus-schedule-native/actions/workflows/native-ui.yml)，选择待验证的分支和范围。常规推送不触发这项验证。

| 验证范围 | 用途 |
| --- | --- |
| `ink` | 两台模拟器并行执行。一个任务导出墨间深浅色页面、人物与组件布局，另一个执行内存数据检查和全部交互用例。 |
| `week-ink` | 15 种周课表布局，并检查切周、五天与七天、单日加课、冲突、搜索、设置分类、取消删除课程、待办、新建学期、首启与深浅色切换。 |
| `release-check` | 检查首次安装、跳过与恢复、学期作息、大字号、手动建课、教师备课、授课模板、双身份切换及隐私政策。 |
| `course-links` | 检查课程和待办链接、返回对应学期、冲突课程、双身份锁屏选择与移动学期前的隐私提示。 |
| `campus-style`、`appearance-check` | 检查人物互动、静态模式、纪念日置顶、深浅色切换及导入。 |
| `exam-tasks`、`smart-agenda` | 前者检查教务授权、应用与撤销、教师身份清理旧连接、考试与待办、合班导入、收起键盘保留草稿、模板扩容和重复导入。后者检查跨学期待办跳转。 |
| `full` | 运行完整的传统截图流程。墨间专项验收另选 `ink`。 |

教务验证使用模拟器专用的虚构数据、本机 WebKit 页面和隔离的响应，不访问真实学校，不读写个人登录会话。验证范围和真机步骤见[首次使用与双身份验收](首次使用与双身份验收.md)。

工作流定义见 [native-ui.yml](../.github/workflows/native-ui.yml)。主要步骤如下。

1. 用 Node 生成并检查 Xcode 工程。
2. `swift test` 验证共享规则。
3. Xcode 编译主 APP 与 Widget Extension，模拟器构建不使用签名。
4. 单独记录模拟器启动结果，再执行 `capture-ui.sh`。
5. 上传模拟器 App、截图、检查结果和日志后关闭模拟器，产物保留三天。

默认 `runtime=ios27` 使用 `xcode-27` 镜像，要求 iOS 27 或更新的 SDK 和模拟器。另选 `ios26` 时在 `macos-26` 上验证 iOS 26 兼容性。两个选项分别检查 SDK 与模拟器版本，所选环境缺失时会停止。这个选项只用于界面验证，TestFlight 签名任务继续使用 Xcode 27。

`ink` 和 `week-ink` 均会从上课中的周课表打开当天安排和课程详情。测试从实际按钮的画面采样，分别核对深浅色下的卡片背景、人物底色与明暗差异，并保存深浅色截图。当天课程图标在打开详情前与返回时各检查一次。今日页分别比较插画与课名按钮的左右边缘。

墨间截图和首启检查会在启动模拟器前编译画面检查工具。每个作业最多 55 分钟，其中启动最多 12 分钟，截图、交互和导出附件共用 45 分钟。

## 早期环境记录

2026-10-30，EAS 上传后提示当前账号本月免费 iOS 构建额度用尽，因此本次没有创建可编译的 EAS 构建。它与 Apple Developer Program 会员无关。未购买 Expo 订阅；改用用户已登录的 GitHub 账号和私有仓库。

连接器支持读写仓库与读取构建结果，但当前没有创建仓库或手动启动工作流的接口。这些必要操作通过已登录的 GitHub CLI 完成，令牌未写入工程或工作流。

## 墨间验收结果

- `ink-review` 包含 SwiftUI 截图及三份实时活动布局测量记录。检查长课名、辅助大字和三种角色时要同时查看测量结果与画面。
- `ink-interaction-images` 包含交互截图、附件索引、测试汇总及内存数据检查结果。需要诊断失败时再下载 `ink-interaction-proof` 的完整结果包。
- `native-ios-ui-proof` 包含模拟器 App、构建与运行日志及对应任务的截图。首次使用请核对浅色和深色空课表中两个入口的实际行为。

## 交付边界

这项工作流仅生成无签名的模拟器产物。真机架构编译与签名上传由独立的 [TestFlight 工作流](../.github/workflows/testflight.yml) 执行。系统组件与灵动岛截图复用扩展视图，在模拟容器里排版。真实系统托管、App Group 共享、iCloud 跨设备和后台结束时机需按[真机内测清单](真机内测清单.md)另行验收。

## 官方来源

- [GitHub macOS 26 镜像与模拟器列表](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md)
- [GitHub Xcode 27 镜像公告](https://github.com/actions/runner-images/issues/14404)
- [checkout 官方说明](https://github.com/actions/checkout)
- [upload-artifact 官方说明](https://github.com/actions/upload-artifact)
