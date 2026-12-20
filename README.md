# 课间册 · iOS 原生工程

当前内测构建（2026-11-21 核对）为课间册 **1.0（110.1）**，源码提交 `08bd9bb`。App Store Connect 显示构建有效，已加入「本人真机测试」并处于「正在测试」。正式发布草稿和外测各自选取构建。 [签名与上传](https://github.com/ithtelab/campus-schedule-native/actions/runs/44874355291) · [发布源码的模拟器回归](https://github.com/ithtelab/campus-schedule-native/actions/runs/44870051032)

历史 TestFlight：6.1 安装失败，7.1 外测提交返回 Apple 422；现按用户要求，旧 App 的所有构建均已过期，旧公开链接停用。历史凭证见 [TestFlight 发布](docs/TestFlight发布.md)，不再把旧测试资格视为当前可用。界面和功能代码仍保留；本轮重建的是分发配置。

正式构建初次启动为空课表，使用 SwiftData 保存个人数据。模拟器可显式启用独立样例用于截图验收。课表、考试、待办及纪念事件接入各自的提醒或组件入口，教务网页导入兼容性按学校实际验证。课程提醒续排与实时活动在后台的执行时机由 iOS 调度。历史实施记录见 [第二批实施记录](docs/第二批实施记录.md)。

## 已实现布局

- **今日**按日期组织课程、考试与待办。临时换教室时突出新门牌，已结束课程可以展开查看。切换日期只影响查看内容。勾选待办后可直接撤销，逾期项目汇总到待办总览。
- **周课表**默认五天，可切换到七天或按天查看。左右滑动切周，搜索课程、教师与调课后的地点。重叠的课程可分别打开，长按投纸篓只触发互动。
- **课程详情**区分整门课程和本次安排，可调整单次时间与地点、停课、补课、查看或编辑关联待办。系统入口按学期和课次打开「本次课程」，编辑收在操作菜单中。
- **桌面与锁屏**提供课程、智能课间、最近考试、纪念事件四类组件。课程实时活动支持锁屏、灵动岛紧凑态、最小态和展开态。后台清理由系统调度。
- **墨间**采用原生矢量图。设置中可选棒球帽女生、耳机男生或校园小猫，并调整纸面、装饰密度与互动。升级时，旧蓝色主题恢复上次的黑白纸面偏好。显示模式可选跟随系统、浅色或深色。
- **设置**包括多学期与作息、教务网页或文件导入、考试与纪念事件、提醒、iCloud 同步和数据管理。教务导入先预览再确认，保留手动添加入口。

## 目录

```text
CampusSchedule/
  App/                 应用与导航入口
  DesignSystem/        统一视觉与共享组件
  Features/
    Today/             今日安排
    Schedule/          周课表
    CourseDetail/      课程详情
    CourseEditor/      添加课程
    Settings/          设置、学期与作息
  PreviewData/         演示数据与可观察状态
  Resources/           校园插画、标题字体与许可证
Shared/                课程规则、系统快照与组件内容
Widgets/               WidgetKit 与实时活动扩展
Tests/                 共享规则测试
.github/workflows/     macOS 原生验证与截图
ios/                   EAS 所需原生工程与空 Podfile
scripts/               Windows 工程生成、配置检查和模拟器启动工具
app.json               EAS 项目标识（不引入 Expo 运行时）
eas.json               模拟器构建配置
```

## Windows 与 macOS 工作流

真机内测发布配置与当前状态见 [TestFlight 发布](docs/TestFlight发布.md)。云端 `validate` 编译真机架构，`upload` 签名并上传；未确认 Apple 处理和测试权限前不称已可安装。

原生界面验证选择 `ink` 后，在独立模拟器并行检查界面截图和交互。截图包中的系统组件与实时活动使用实际 SwiftUI 视图模拟容器。真机验证请按[内测清单](docs/真机内测清单.md)检查。

Windows 编辑 Swift 文件，用 `npm run prepare:ios` 更新原生工程并提交 Git。生成脚本不依赖 Xcode，Swift 编译在 macOS 进行。验证与截图流程见 [GitHub 云端验证](docs/GitHub云端验证.md)，原 EAS 配置仍保留在 [Expo 云端预览](docs/Expo云端预览.md)。

最低支持 iOS 18.0，当前云端使用 Xcode 27.1 编译并在 iOS 27 模拟器验证原生外观。若云端缺少所需 SDK，应停止构建并调整环境，不把缺少 SDK 误判为源码验证成功。

macOS 上可在项目根目录运行：

```sh
npm run prepare:ios
xcodebuild -project ios/CampusSchedule.xcodeproj -scheme CampusSchedule -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

随后用 Xcode 打开生成工程，运行 iPhone 模拟器。真机签名与 TestFlight 上传流水线已配置，密钥通过 GitHub Actions Secrets 提供；普通 UI 验证不触发发布。

## 验证状态与后续验收

独立课程查看页已通过 [云端验证 41635809294](https://github.com/ithtelab/campus-schedule-native/actions/runs/41635809294)：316 项规则测试、主 App 与扩展编译、内存数据保护检查，以及冷启动/已有编辑页/重复打开/失效课程的真实 UI 自动化通过；显式浅色与深色截图已检查。仍需在新签名测试包上验收真实系统组件点击。

2026-11-03 的发布源码 `161a599` 通过 312 项规则测试、主 App 与扩展编译、App 内存 Store 数据回归和部分持久化检查。原生截图工作流整体超时，未完成的后段检查不视为通过；共享容器在该模拟器环境不可用，实际组件交互和后台实时活动仍需真机验收。独立签名上传流程成功。详见 [数据可靠性实施](docs/数据可靠性修复实施.md) 和 [71.1 发布记录](docs/TestFlight-71.1-发布记录.md)。以下记录为历史阶段证据。

首轮手绘版本通过 [GitHub 构建 41081745951](https://github.com/ithtelab/campus-schedule-native/actions/runs/41081745951)：Xcode 27.1 编译主 APP 与扩展，12 项规则测试、六个人物资源/字体加载、深浅色实际吸顶和本地重启读回检查通过。该记录为历史基线，当前修复版本的编译、截图与边界见 [首轮真机反馈修复](docs/首轮真机反馈修复.md)。

第二批早期验证包含六项课程规则测试，后续已扩充为二十八项。真实系统组件、通知和灵动岛仍需签名后的真机验收；后台自动下课结束尚未实现可靠机制。相关业务边界见 [第二批实施记录](docs/第二批实施记录.md)。以下为此前 UI 阶段记录。

第二版已通过 EAS 云端 Xcode 27.0 编译，在 iOS 27.0 / iPhone 17 模拟器启动并导出十二张截图：五个页面的深浅色版本，以及七天课表与辅助功能大字体列表，保存于 `screenshots/`。已检查截图并修复日期截断、时间轴错位、大字体时间拆行。尚未完成触控交互、业务自动化测试和真机验证。当前 Expo 账号尚无交互式 EAS Simulator 权限，截图不代表浏览器交互预览已可用。

此前 UI 阶段曾使用无签名模拟器验证，当时尚未配置发布；正式应用标识、签名与 TestFlight 流水线现已配置。此前 EAS 构建记录为历史证据，不代表当前源码；EAS 免费 iOS 构建额度曾用尽，未购买额外订阅，后续验证使用 GitHub macOS 环境。

后续验收仍需检查：小屏 iPhone 与 iPad、VoiceOver、减少透明度、横竖屏、课程详情打开关闭、周次切换、表单添加/取消/保存、提醒设置显隐及长文本。周网格默认五天同屏，辅助功能大字体改用按天分组列表。UI 规范见 [UI设计规范.md](docs/UI设计规范.md)。

此阶段不加入仅复述静态布局的自动化测试。真实课程时间规则、数据合并与通知排程落地时再添加针对性的测试。

## 许可

本项目以 [PolyForm Noncommercial License 1.0.0](LICENSE) 发布，全文见 `LICENSE`。

- **允许**：个人学习、研究、实验、测试、业余项目；慈善机构、教育机构、公共研究机构、公共安全或卫生机构、环保组织及政府机构的非商业使用。
- **禁止**：任何商业用途，包括但不限于销售、以本项目或其衍生作品提供付费服务、将其集成进商业产品、或在企业内部用于营利性经营活动。

需要商业授权请另行联系版权持有人。


## 隐私与提交保护

无论仓库可见性如何，真实手机号、个人邮箱、签名密钥等都不得进入版本历史。`.githooks/pre-commit` 会在每次提交前扫描新增内容，命中后拒绝提交并提示改用 `.tool-cache/`（已被忽略）。

首次克隆后需启用一次：

```bash
git config core.hooksPath .githooks
```

App ID、Team ID、构建编号等元数据不属于隐私，可正常记录。
