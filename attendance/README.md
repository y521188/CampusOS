# CampusOS 学习通签到协作服务

Go 1.26+，PostgreSQL 17。仅协调邀请、选人和分享结果，不接收学习通凭据、原始二维码，不替任何人提交签到。使用独立数据库，管理员执行一次 schema.sql。应用角色只读 cx_session、cx_activity、cx_scan，可读写 cx_link、cx_batch、cx_choice。禁止应用角色建表或写入前三张表。

在本目录运行 `go test -count=1 ./...`。设置 TEST_DATABASE_URL 为一次性测试库的 lib/pq 键值连接串，需建 schema 权限，未设置会跳过集成测试。测试使用合成数据。
设置 DATABASE_URL 和 INVITE_ORIGIN（受控 HTTPS 源，无尾斜杠），运行 `go run .`。仅监听 127.0.0.1:8080。上线前需配置 HTTPS 反向代理、按用户限流、禁记请求体和认证头，并由客户端关联邀请域名。不要将邀请片段发送给统计服务。

## 可信输入

现有客户端尚无以下写入方。缺少相应记录时请求不能取得对应权限。写入方必须独立验证平台、用户、会话及动作，禁止直接采信客户端声明。

- 登录服务验证本人后签发独立的随机 32 字节 CampusOS 令牌，编码为小写 hex。把编码文本的 SHA-256 字节摘要、不可复用的匿名用户编号和有效期写入 cx_session。退出即删。换设备使用新会话、相同编号。
- 平台读取服务为已核对的参与者写入 cx_activity，按用户、课程、活动记录截止时间。只有核实平台成功回执才将 signed 置真。
- 扫码服务验证所选批次的所有者、当前会话、课程及本次扫码后写入 cx_scan，绑定批次、会话摘要、活动和平台有效期。服务不额外延长有效期。

## HTTP 调用顺序

所有请求使用 Bearer 认证。POST 传 JSON，GET 无参数。编号均为字符串。

1. A POST /links 发送 {} 获得 id 和 link。B POST /links/import 发送 {"link":"完整链接"} 领取一次。邀请无固定期限，使用或撤销即失效。
2. GET /links 查询 me 和双方关系。A 核对领取人后 POST /links/accept 发送 {"id":"关联编号"}。双方均可 POST /links/remove 传相同字段撤销邀请、拒绝或解除。重新关联不会恢复旧选择。
3. B POST /batches 发送 {"course":"42","links":["关联编号"]}，本人自动参加，最多选择 20 个不同好友。取得批次 id 后再扫码。
4. B POST /batches/scan 发送 {"id":"批次编号","activity":"77"}，绑定已核验的活动。撤销后人数变化须重新选人。GET /batches 获取已发起的批次及本人收到的邀请。
5. 参与者本人 POST /batches/confirm 发送 {"id":"批次编号"} 同意向发起人展示本次结果。invited 为等待同意，awaiting_receipt 为等待回执，verified 为平台确认，closed 为已截止且未确认。参与者互不可见。
6. 错误码 400 参数错误，401 登录无效，404 不存在或无权限，409 重复，503 服务异常。不确定时重新读取状态。
