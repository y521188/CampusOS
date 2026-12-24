# CampusOS

Android 优先的学习助手。打开应用后可以连接平台或点「先看看」体验待办、任务附件、示例讲解、历史对话和周课表。主题选择保存在设备上，演示对话只在本次运行保留。未接入真实任务、课表、通知、模型或作业草稿。

Android 9 以上支持从「平台管理」进入学习通、U 校园和中国大学 MOOC 的网页。Android 15 模拟器已验证可到达登录入口。未测试真实账号和学校单点登录。网页关闭仅返回状态提示，应用不会判断账号已登录。浏览器可能保留登录态，当前没有应用内清除按钮，使用后请在平台网页自行退出。

## 本地开发

本机验证环境为 Flutter 3.47.9、Dart 3.13.7、Python 3.12 和 Android SDK。安装 Flutter 和 Android 工具链后，在仓库根目录运行以下命令。新克隆需要单独启用 Git 钩子。

~~~sh
git config core.hooksPath .githooks
flutter pub get
python -B tool/test_check.py
python -B tool/check.py
dart analyze
flutter test
flutter build apk --debug
~~~

## 依赖边界

| 区域 | 职责 |
| --- | --- |
| lib/main.dart，未来的 presentation | 展示与用户输入，只经服务调用业务 |
| services | 编排任务、账号操作互斥、错误处理 |
| planning | 纯函数识别意图、校验任务、按截止时间排序 |
| data | 本地模拟数据源 |
| external | 三个平台的入口策略、AndroidHost、本地模拟辅导 |
| monitoring | 仅按事件和成败计数，监控故障不改变业务结果 |
| contracts | 无平台依赖的公共接口和数据类型 |

lib/bootstrap.dart 是装配入口。mobileWorkspace() 共享账号服务和演示服务。AndroidHost 通过平台通道打开原生 Activity，每个平台使用独立进程和 WebView 数据目录。顶层跳转只接受配置中的 HTTPS 域名。原生端不向 Dart 返回网页内容、表单字段或 Cookie。域名配置仍需真机验证。

## 评审与检查

请阅读 [贡献流程](CONTRIBUTING.md) 与 [Agent 规则](AGENTS.md)。每个 PR 只交付一个目标。所有者在本地验收自己的界面修改，外部 PR 需所有者在 GitHub 确认。后端由独立 AI 评审。公开 PR 差异会用于 本地 Codex 发起的独立评审，请勿上传任何敏感信息。

## 真实能力接入前

1. 列出每个动作的信任边界、失败模式和测试，当前只允许本地演示。引入真实工具前建立唯一能力注册表并拒绝未知调用。
2. 登录由用户在平台页面完成。浏览器宿主负责隔离存储、逐次校验跳转、按平台清除。模型不得获得凭据、可解析会话引用或原始网页。
3. 每次执行重新检查账号、平台和动作权限。模型出站字段须单独审批并过滤。拒绝、取消、重试、恢复都走同一检查。
4. 用真机覆盖跨平台隔离、过期、重定向和中断场景。未来写入只允许用户确认后的草稿，最终提交交给用户。

[手机首版界面文字提案](docs/手机首版界面提案.md)

## License

[MIT](LICENSE) © 2026 y521188
