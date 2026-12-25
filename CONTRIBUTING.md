# 一个 PR 一个目标

每个 Agent 在独立 worktree 中工作。前端先确认方案，再开发。当前由所有者在本地验收自己的修改。其他贡献者的所有 PR 都需所有者在 GitHub 确认。不要让 Agent 使用所有者的 GitHub 会话代批。

~~~sh
git fetch origin
git worktree add -b be/task-order ../campus-task-order origin/main
cd ../campus-task-order
git config core.hooksPath .githooks
~~~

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

| 类型 | 审核 |
| --- | --- |
| UI | 所有者验收前端。附带测试或文档时加独立评审，资源变更保留 APK 构建 |
| BE | 独立后端评审，常规 Dart 改动无需 APK |
| SEC | 安全与后端一致通过。含外部适配器和 Android 原生逻辑。原生 src 按可见变更处理 |
| CONTRACT | 架构、安全、兼容三票到齐，安全同意且至少两票同意 |
| INFRA | 架构和安全须一致通过。仅所有者本仓库 PR 新增或修改 docs 直属的普通文字记录，且前后均无敏感内容、界面变动时可免评。删除、README、指令、代码块、外链和外部 PR 保留评审 |

用户可见变更必须标记 visible=true。涉及登录、凭据或授权等敏感改动须使用 SEC 或适用的契约、工程类型，并设 sensitive=true。普通服务和敏感适配器只有同一目标才可合为 SEC。界面、契约和后端分别提 PR。生产代码增删超过 300 行或 8 文件加派范围评审，超过 600 行或 15 文件拆分。测试、文档与 pubspec.lock 单列。含 AI 评审的完整补丁超过 24000 字节须拆分，避免截断。路径检查不能确定业务语义，评审也要判断是否夹带其他功能。

暂存后运行 `python -B tool/check.py --plan origin/main`。服务层、入口和装配也走 SEC。路径、Dart 或文档命中敏感规则须标记 sensitive=true。

| 输出 | 提交前的验证 |
| --- | --- |
| docs | 检查清单、分层和格式，核对链接。主线核验身份和补丁 |
| test | 运行 `python -B tool/test_check.py`、`flutter pub get --enforce-lockfile`、`dart analyze` 和 `flutter test --no-pub`。保留界面本地验收 |
| full | test 后运行 `flutter build apk --debug --no-pub`。原生、资源、构建依赖、工程规则、契约、未知输入和非文档主线推送走此档 |

评审与构建分别判定。纯 Dart 应用与常规测试改动在 PR 走 test，合入主线仍构建 APK。包含模型、登录等敏感逻辑时仍须标记敏感并由安全和后端评审。范围加审、界面验收、签名和自动合并条件不变。纯文档仍按原规则决定是否免评。

提交后运行 `python -B tool/check.py origin/main HEAD`。免评文档仍查敏感信息及 24000 字节上限。同版只评一次，随后查询远程结果。拒绝后修订，主线更新后重跑。

当仓库变量 OWNER_LOCAL_REVIEW 为 true 时，GitHub 返回的 PR 作者和仓库所有者必须是同一个个人账号，且来源、目标仓库的名称和 ID 都与本仓库一致，才免去线上确认。此规则信任所有者的本仓库分支，无法区分同一账号的操作者或分支后续推送者。不要共享账号或允许外部人员向此类分支推送。关闭或删除开关后，所有者的界面、原生 src 和其他可见变更恢复线上确认。开关变动后需更新待审 PR 触发新检查，已发布的状态不会自动撤销。

其他人、Fork 和身份不明的 PR 均由仓库所有者手动发一条独立评论。可见变更使用 `/approve-ui <完整 head SHA> <完整 base SHA>`，其余使用 `/approve-pr <完整 head SHA> <完整 base SHA>`。从审核运行日志复制命令。提交或基线变化后重新确认。所有 PR 的 CI、签名票数和自动合并范围不受本地验收开关影响。

审核运行在受信任、干净、与远程 main 一致的工作区。PR 作者不应持有审核机密钥。每次创建或更新 PR 后由主 Agent 在审核机上运行 python -B tool/local_review.py <PR号>。它只读取 Git 对象，每个角色单独调用一次本机登录的 Codex CLI，无需向 GitHub 上传模型密钥。若评审机离线、配额不足或缺票，禁止合并。评审机使用独立 Ed25519 密钥 ~/.campusos-review/votes_ed25519，在 GitHub 仓库变量 CAMPUS_REVIEW_KEY 中配置公钥。签名绑定仓库、PR 编号、候选和基线提交，公钥不在 PR 更新范围内。同一账号运行多个模型会话无法证明不同人员参与。密钥只证明审核机签过该决议。评审前拦截常见令牌、认证头、邮箱和手机号，日志只记角色、决策与固定分类码，冲突票必须修订后重审，检测不能覆盖所有敏感信息。仅所有者本仓库的非界面、非 INFRA PR 可自动合并。INFRA 通过受保护主线的评审后单独手动合并，禁止工作流自行合并规则变更。

同一补丁的独立角色并行评审，最多四个 CLI 进程。各角色独立读取同一补丁，全部返回后按原规则签名和计票。超时或进程异常时不签发不完整的票据。

## 本地串行队列

主 Agent 在干净的最新 main 上运行。先逐项确认来源、验收范围、本地测试和完整提交号。按依赖顺序显式列出已授权的所有者本仓库 PR。需要 Git 2.38+、gh、现有评审环境及仓库写入权限。

~~~sh
python -B tool/merge_queue.py "13=$HEAD_13" "15=$HEAD_15"
~~~

同一仓库仅运行一个本地队列。队列先用 Git 对象预检，再按指定提交请求 GitHub 同步分支，核对双亲和文件树。只从单独检出的远程 main 执行本地签名评审，不运行候选代码。已有同版票据时等待远端验签。没有合并权限变更，符合原规则的 PR 仍由原工作流自动合并。可见变更先本地验收，工程变更由所有者单独手动 Squash。队列只观察合并结果，核对基线和文件树后再处理下一项。

暂时性读取错误在 1、2、4 秒后重试。发布签名和请求同步不自动重发。同一提交有多个构建时检查最新的 GitHub Actions 验证任务，过期的取消记录不会覆盖新构建。队列仍须等待实际合并并核对结果。

队列在 Git 公共目录的 campus-queue.json 原子保存当前进度。中断后先更新干净的 main，在原命令的脚本名后加 `--resume`，保留完整参数与顺序。恢复会核对主线、提交和同步树，已合并的当前项须再次验明结果。成功后移除进度文件。启动新队列会覆盖旧进度。

冲突、意外换版、拒绝、检查失败或等待一小时后停止。修订后以剩余 PR 的最新完整提交号启动新队列。其他设备的队列和单独运行的工作流不受本地锁控制。

## 主线保护和回退

仅允许 Squash。管理员也须走 PR，不允许强推或删除主线。启用严格的 CampusOS / verify 和 CampusOS / signed review 两项检查，限定 GitHub Actions 为来源。核实远程保护后才可把仓库变量 AUTO_MERGE_VERIFIED 设置为 true，变更保护前先关闭。没有验证时自动合并默认关闭。基线变动必须更新分支。编辑 PR 触发重新审核，人工票需重新确认。

回退时创建独立分支，先执行 git revert --no-commit <合并提交>，再用 git restore --source=HEAD --staged --worktree -- changes/<原功能>.json 保留历史清单。另建 changes/revert-<原功能>.json 声明本次回退目标，提交并正常走审核。
