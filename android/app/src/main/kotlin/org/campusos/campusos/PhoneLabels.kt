package org.campusos.campusos

/** The network may see only these fixed captions, never arbitrary screen strings. */
internal object PhoneLabels {
    private val navigation = setOf(
        "首页","我的","我","发现","工作台","课程","我的课程","课程表","课表","作业","我的作业","待办",
        "学习","学习任务","学习空间","资源","文件","文档","书架","收藏夹","笔记","目录","章节",
        "课程列表","课程详情","任务","任务列表","日历","今天","本周","上周","下周","下个月","上个月",
        "搜索","查找","筛选","分类","更多","展开","收起","上一页","下一页","全部","列表","详情",
        "时钟","世界时钟","秒表","计时器","闹钟","天气","城市","本地","最近","主页","浏览","图书馆",
        "Home","Library","Browse","Search","Courses","Files","Today","Next","Previous","Calendar",
        "Clock","Alarm","Stopwatch","Timer","World clock","Recent","Recents","Explore","Tasks"
    )
    private val protected = Regex(
        "密码|口令|验证码|校验码|安全码|登录|登陆|注册|支付|付款|转账|收款|人脸|指纹|授权|银行卡|下单|签署|" +
        "交卷|交作业|提交|签到|考试|删除|发送消息|安装应用|password|passcode|verification code|otp|sign[ -]?in|" +
        "log[ -]?in|payment|checkout|transfer|authorize|submit|delete|purchase|permission|confirm identity",
        RegexOption.IGNORE_CASE
    )
    fun blocked(value: CharSequence?): Boolean =
        value != null && (value.length > 1500 || protected.containsMatchIn(value))

    fun navigation(text: CharSequence?, description: CharSequence?): String? {
        val labels = listOfNotNull(text, description).map { it.toString().trim() }
            .filter { it.isNotEmpty() }.distinct()
        return labels.singleOrNull()?.takeIf { it in navigation }
    }

    fun writable(hint: CharSequence?): Boolean =
        hint?.toString()?.trim() in setOf("搜索", "请输入搜索内容", "搜索课程", "查找", "Search", "输入文字", "标题", "笔记标题", "Title")
}
