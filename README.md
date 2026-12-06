# 电波桌宠

可自定义立绘与 AI 的 Windows 陪伴型桌宠。当前为 M0 桌面交互原型。

## 启动

在 Windows 解压后双击 `启动电波桌宠.cmd`，或运行 `powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File .\ElectricPet.ps1`。右击桌宠或双击托盘图标打开设置。托盘菜单可显示、隐藏或退出。

- 透明窗口，支持拖动、置顶、托盘恢复及位置保存。
- 从本机导入待机、悬停和点击立绘。支持 PNG、JPEG、BMP，推荐透明 PNG。
- 设定当前尺寸、最小尺寸和最大尺寸。默认 240，默认区间 100–600，允许在 64–800 DIP 内调整。
- 在「外观」选择跟随 Windows、日间或夜间。黑白为默认主题，主题库内置雾紫电台、奶油手账和复古终端，每套都有日夜版本。可用十六进制色值覆盖侧栏选中色。
- 设置与导入立绘保存在本机 LocalAppData/ElectricPet。

运行 `powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File .\ElectricPet.ps1 -SmokeTest` 可检查设置窗、尺寸裁剪、主题切换与持久化。点击穿透、拖动及混合 DPI 仍需桌面交互验证。

[产品需求与里程碑](产品需求.md)
