# 用户授权的文本模型请求

在可信后端创建 ModelApi(provider, model, authorize, account: account)。调用 ask(question) 时，授权回调收到供应商、模型、原文和可选 Cloudflare 账号。仅用户同意这一次具体发送后，才从受信任的凭据来源返回对应 API key。拒绝返回 null。不得把此回调或 AndroidHost 暴露为模型工具。当前未接设置页、持久化密钥、网页登录额度、图片或流式输出。

Android 固定云端 HTTPS 目标，禁重定向，单请求，不带课程账号或历史记录。正则只能拦截部分敏感文本，仍需用户检查原文。收到不支持的回复或超时，交由调用方处理，不自动重试。使用提供方支持的文本模型名。部分套餐限制客户端用途，需以供应商授权为准。

根据 [Mika 预设目录](https://github.com/wangzan101/Mika/blob/a473c1c4f15150eb7e93d32cbe1d72d40d8d3129/app/src/main/java/com/wangzan101/mika/settings/ProviderPresets.kt) 中公开的服务地址独立实现，未引入其源代码。支持 23 个云端配置。暂不支持自定义地址、Ollama 和 LM Studio。离线测试验证序列化与响应分型，尚未验证线上可用性。
