# 单页读取

仅限可信应用调用 WorkReader().read(Campus.chaoxing / Campus.unipus / Campus.mooc)，U 校园 AI 版另传 uai: true。沿用平台登录容器。学习通打开移动作业列表，其他平台由用户在网页内导航到作业页，点页首返回时才读取当前页面的具名作业字段，系统返回不读取，不遍历子框架。不抓 Cookie、网页全文、答题内容或链接。

page 只代表当前页识别出待办，partial 表示有未识别条目或受限框架。login 提示需要登录。unknown 和 unavailable 不能当作空列表，也不能当作已登录凭证。仅转换带完整年份的北京时间截止日期；页内 ID 不得用于跨会话关联或提交。用户原有登录入口保持原样，未接入 UI。学习通列表结构参考 [StudyDash](https://github.com/zhihang64/studydash/blob/252bd74a5b7e64d406b6c9b809420960b2544d7d/src/studydash/providers/chaoxing.py)，其他平台的选择器待已登录实页校准。离线测试使用 Node 运行无网络的合成文档。
