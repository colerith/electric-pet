# 电波桌宠

可自定义立绘与 AI 的 Windows 陪伴型桌宠。当前为 M2 首批，支持 AI 对话、待机发言和语音朗读。

## 运行

下载 [ElectricPet.exe](dist/ElectricPet.exe)，在 Windows 10／11 x64 双击运行。程序在独立窗口中运行，使用 Windows 随附的 .NET Framework 与 Windows PowerShell 运行时，启动过程没有终端窗口。

1. 右击桌宠，在菜单里打开「设置」，进入「AI 与会话」。
2. 选择服务商，填写模型 ID 和 API Key。也可以设置系统提示词。点「测试连接」可验证当前表单，点「保存并启用」将该配置用于聊天。
3. 双击桌宠或在菜单选「打开聊天」。可用 Ctrl + Enter 发送。失败的消息可重试，新对话会清除当前这份本地会话。

| 选项 | 接口 |
|---|---|
| OpenAI、OpenAI 兼容、DeepSeek、硅基流动 | Chat Completions |
| Claude | 原生 Messages |
| Gemini | 原生 generateContent |

各服务商独立保存配置。连接测试会向模型发一条短消息，可能产生用量。聊天发送近期历史给当前启用的服务商，应用启动时从本机读取上一次会话。API Key 通过 Windows DPAPI 以当前用户身份加密，设置和聊天记录存放于 `%LOCALAPPDATA%\ElectricPet`。OpenAI 兼容配置允许使用本机 HTTP 服务，其余远程端点使用 HTTPS。

桌宠支持托盘管理、立绘与差分导入、大小上下限和应用内主题。外观可选黑白、雾紫电台、奶油手账、复古终端，可跟随系统或手动选择日夜模式。

## 待机发言和语音

- 在「待机发言」中每行填写一条台词，或填写生成数量并用当前 AI 生成。每次可生成 1–20 条，台词库总数上限 20。AI 台词先追加到编辑框，经确认保存后参与待机轮播。
- 启用后，电脑闲置达到设置分钟数时，桌宠会在上方显示气泡。连续闲置期间只显示一次，全屏和免打扰时段自动跳过。预览可以立即查看正在编辑的台词。触发仅使用 Windows 空闲时长。
- 在「语音」配置 Fish Audio 或 MiniMax，保存音色 ID 并试听。聊天回复和待机发言可分别开启朗读，默认关闭。

## 构建与验证

开发者可用 Windows PowerShell 运行 `Build.ps1` 构建 `dist/ElectricPet.exe`。已打包 EXE 可直接使用。启动检查使用 `--smoke-test`，包含窗口、设置主题和配置持久化。模拟服务集成检查使用 `python tests/mock_ai.py dist/ElectricPet.exe`。

本批次使用完整文本回复，流式显示、完整人设及世界书编辑仍在 M1 后续范围。各服务商实网测试需相应账户、模型和密钥。屏幕画面理解仍在 M3。

[产品需求与里程碑](产品需求.md)
