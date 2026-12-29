# 一个 PR 一个目标

从最新主线创建独立分支和工作区，保留原工作区的修改。

~~~sh
git fetch origin
git worktree add -b be/task-order ../campus-task-order origin/main
cd ../campus-task-order
git config core.hooksPath .githooks
~~~

每个独立步骤验证通过后提交，及时推送并创建 PR。需求范围以用户指令为准，涉及界面时提供行为说明和截图。除纯前端截图验收外，不要求人工批准、逐个版本验收、Agent 评审或签票。变更上线前仍要通过自动检查，应用内的授权和隐私保护照常执行。

在 changes/ 下新增唯一文件，例如 changes/task-order.json。旧清单不能修改。files 必须按字典序列出相对 main 的全部变更路径，含测试和删除的文件，不含清单自身。重命名按删除和新增列出。不要将另一个无关目标塞进同一份清单。

~~~json
{
  "feature": "task-order",
  "type": "BE",
  "goal": "相同截止时间下保持任务排序稳定",
  "files": ["lib/planning/plan.dart", "test/foundation_test.dart"],
  "visible": false,
  "sensitive": false,
  "acceptance": "相同截止时间按平台和任务 ID 排序",
  "rollback": "回退本次合并提交"
}
~~~

## 变更范围与测试

按变更范围选择 UI、BE、SEC、CONTRACT 或 INFRA。前端、后端、契约和工程规则分开。涉及界面或 Android 原生 src 要设置 visible=true。凭据、隐私、授权、真实操作和敏感配置要设 sensitive=true。单项变更最多 600 行、15 个生产文件。保留历史清单，不从仓库文字推断授权。

暂存后在自己的独立工作区运行 `python -B tool/local_ci.py origin/main`。脚本对照本地的主线快照，按下面的范围自动执行检查。首次运行需备好 Flutter、Pub 和 Gradle 依赖缓存。断网时仍能使用已缓存的依赖。未通过时不会生成成功记录。

通过后再提交并推送。由可信主线的 deliver.py 在创建 PR 前向 GitHub 发布与候选提交、主线和完整文件树绑定的实际测试结果。断网时保留用户目录下的本地记录，恢复后核对远端状态再继续。不要手写测试记录、执行外部 PR 代码或导入其他人提供的记录。

| 输出 | 提交前的验证 |
| --- | --- |
| docs | 核对清单、依赖分层、文件格式和链接 |
| test | 运行 `python -B tool/test_check.py`、`flutter pub get --enforce-lockfile`、`dart analyze` 和 `flutter test --no-pub` |
| full | 完成 test 后运行 `python -B tool/android_compile.py`，核对 Android 构建输入 |

提交后运行 `python -B tool/check.py origin/main HEAD`。本地检查对 lib 的改动也会编译 Android。GitHub 只复用本仓库所有者的匹配结果。PR 核对候选及合并文件树，主线核对 Squash 父提交及文件树，不再重复运行相同测试。没有匹配结果、外部提交、手动重跑和打包时保留独立检查。工程规则、构建配置和契约执行 full。不要在 CI 中给候选代码提供写权限或长期凭据。

## 纯前端截图验收

只改界面布局、样式、文案或前端交互时，向用户提供实际界面的截图即可。附带相应的前端测试或因涉及敏感界面标为 SEC，仍按实际改动范围判断。截图应覆盖改动的关键状态，隐去密钥、账号等隐私信息。

优先用 Flutter 组件测试渲染截图，或从已运行且包含本次改动的预览中截图。无法取得真实截图时，说明原因，不得为了截图自行打包或安装 APK。

用户确认截图后再调用 `tool/deliver.py` 提 PR，无需另交安装包或要求用户安装验收。测试、静态分析和编译检查照常执行。`tool/android_compile.py` 只检查编译和构建输入，不生成 APK。

## 交付与回退

在干净、与远端一致的可信 main 工作区运行。候选提交、主线提交和文件树使用完整哈希。

~~~sh
python -B tool/deliver.py HEAD_SHA --branch BRANCH --title TITLE --body BODY
python -B tool/deliver.py HEAD_SHA --pr NUMBER
python -B tool/deliver.py SQUASH_SHA --pr NUMBER --verify
~~~

首条创建 PR 并跟踪，第二条接续已打开的 PR，第三条核实已合并的主线检查。遇到断网，先查询 PR、提交和构建状态，禁止盲目重放写请求。

GitHub 对同仓库、所有者发起、目标为 main 的非草稿 PR 自动执行 Squash，包括工程规则。其他来源保留测试，不自动合并。合并工作流只用可信主线上的代码，不读取 PR 文本中的授权指令。候选变动、主线变化、检查失败或冲突时，先同步最新主线并重新测试。确认对应主线 CI 通过后才算交付。

关联 PR 可在可信 main 用 `python -B tool/batch.py BASE_SHA NUMBER=HEAD_SHA ... --plan` 预测组合树，在独立测试工作区验证后把 `--plan` 换成 `--verified-tree TREE_SHA`。每项仍核对候选、基线和文件树，不需要人工验收参数。

main 保留 GitHub Actions 提供的 `CampusOS / verify` 严格必需检查，管理员也受约束，禁止强推和删除主线。仓库变量 `AUTO_MERGE_VERIFIED` 控制自动合并。调整保护时先暂停自动合并，检查配置后再恢复。自动化不读取签票密钥，不要求审批评论。

回退时创建独立分支，先执行 git revert --no-commit <合并提交>，再用 git restore --source=HEAD --staged --worktree -- changes/<原功能>.json 保留历史清单。另建 changes/revert-<原功能>.json 声明本次回退目标，按正常流程提交、测试和合并。

## 构建产物清理

1. 批量测试或打包前，检查各工作区和临时目录所在磁盘的剩余空间。每个工作区完成最后一次本地验证或打包就清理一次，任务中断时也检查已完成的工作区，避免多份构建缓存堆积到整批合并后。
2. 先将截图等验收证据保存在构建目录之外。仅在用户明确要求打包时，另存 APK 和 SHA-256 并核对副本。保留待复验资料、排错日志、测试源码、补丁以及其他手写文件。Git 忽略的目录也可能含有这些文件。
3. 仅处理本任务创建的工作区。确认相关进程已结束、后续步骤不再依赖产物，核对实际绝对路径和目录内容。仅删除位于该工作区内、由本任务生成、未被 Git 跟踪且已忽略的可再生成文件，例如 `build/app/intermediates/`、`build/test_cache/`、`build/unit_test_assets/` 和 `.dart_tool/flutter_build/` 下的编译缓存。路径含符号链接、目录联接或其他重解析点，或用途不明时跳过。
4. 不整删 `build/`、`.dart_tool/` 或工作区，不用全仓清扫命令，不动 Git 元数据、共享 SDK、Gradle 与 Pub 缓存。清理后复查 `git status -sb`、交付物及磁盘余量，汇报释放空间、跳过项和原因。

## 按需打包 APK

只有用户明确要求打包 APK 时才打包。此规则适用于本机和 GitHub，也适用于 Debug、Profile 和 Release。要求截图、确认验收、提交 PR 或完成合并都不代表用户要求打包。不得自动启用 `package_apk`。

用户明确要求交付 Release APK 时，从通过验证的最终主线构建并检查签名。两种方式任选一种，记录 SHA-256。如需安装或真机测试，同一版本复用同一 APK。打包或验签失败时停止交付安装包。当前 Release 使用调试密钥，仅供测试，不可作为正式发布包。

- 本机在锁定依赖后运行 `flutter build apk --release --no-pub` 并用 Android SDK 的 `apksigner verify` 检查安装包。
- GitHub 在 main 上手动运行 Android 工作流并勾选 `package_apk`。成功后可下载该提交对应的测试包，保留三天。托管环境的调试证书可能与本机不同。普通推送、PR 和自动补跑不会启用该选项。
