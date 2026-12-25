<p align="center">
  <img src="docs/images/icon.png" width="88" alt="稽之查应用图标">
</p>

<h1 align="center">稽之查</h1>

<p align="center">
  湖南科技学院校园助手 · 查课表、看成绩、连校园网、填综评、看地图
</p>

<p align="center">
  <a href="https://github.com/One-HuaJi/jizhicha/releases/latest"><img alt="最新正式版" src="https://img.shields.io/github/v/release/One-HuaJi/jizhicha?label=Release&amp;color=356b63"></a>
  <a href="#下载与安装"><img alt="Windows x64" src="https://img.shields.io/badge/Windows-x64-426887"></a>
  <a href="#下载与安装"><img alt="Android 8.0 及以上" src="https://img.shields.io/badge/Android-8.0%2B-527556"></a>
</p>

<p align="center">
  <a href="https://github.com/One-HuaJi/jizhicha/releases/latest"><strong>下载最新版</strong></a>　·　
  <a href="https://github.com/One-HuaJi/jizhicha/releases">所有版本</a>　·　
  <a href="jizhicha/tool/README.md">从源码构建</a>　·　
  <a href="https://github.com/One-HuaJi/jizhicha/issues">反馈问题</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/schedule-windows-dark.png">
  <img src="docs/images/schedule-windows.png" alt="稽之查 Windows 版一周课表，使用虚构课程和地点展示彩色课块及分节时间" width="100%">
</picture>

<p align="center"><sub>Windows 版课表预览 · 彩色课块与圆角样式</sub></p>

## 下载与安装

打开 [GitHub Releases](https://github.com/One-HuaJi/jizhicha/releases)，在对应版本的 **Assets** 中按设备选择文件。普通安卓手机优先选第一行。

| 你的设备 | 文件名结尾 | 安装方式 |
| --- | --- | --- |
| Android 8.0+ · 大多数手机和平板 | `arm64-v8a.apk` | 下载 APK，按系统提示安装 |
| Windows 10 / 11 · Intel 或 AMD 64 位电脑 | `Windows-x64.zip` | 完整解压到新文件夹，运行 `jizhicha.exe`，保留同目录的 DLL 和 `data` |
| Android 8.0+ · x86_64 模拟器或设备 | `x86_64.apk` | 先确认安卓系统支持 x86_64，再安装此包 |

Windows 版启动时会请求管理员权限，以便建立校园网络连接。只在确认文件来源并校验后授权。以上三个安装包均为 64 位，暂不提供 32 位 x86 版本。

<details>
<summary>从旧版升级</summary>

v1.1.2 恢复提供 Windows x64 和 Android x86_64 安装包。旧版 Android 客户端会优先选择 ARM64，x86_64 用户首次升级请手动下载 `x86_64.apk` 结尾的文件。

</details>

<details>
<summary>如何校验下载的文件？</summary>

从同一版本下载 `SHA256SUMS`，在下载目录打开 PowerShell，将文件名换成你下载的包名。

```powershell
Get-FileHash -Algorithm SHA256 .\jizhicha-v1.1.2-Windows-x64.zip
```

将输出的哈希值与 `SHA256SUMS` 中对应文件名那一行比对。两者应一致，字母大小写不影响结果。

</details>

## 第一次使用

- **只想访问校内网站**　选「仅连接校园网」。内置校园加速器，使用自己的校园账号连接后即可访问权限范围内的校内资源。
- **想查课表或成绩**　选「连接校园网并进入教务」，再用教务系统密码登录。同步成功后，离线也能查看已保存的内容。

| 在哪里 | 可以做什么 |
| --- | --- |
| 课表 | 按系统日期定位本周，查看教师、教室和上课周次，支持错峰作息与图片、日历导出 |
| 成绩 | 同步最新学期、查看历史成绩，必要时手动刷新全部学期 |
| 更多 | 计算体测成绩，填写综测自评并导出 Word，查看校园地图和报修二维码 |
| 设置 | 切换深浅主题、调整课表配色与布局，在「关于」中检查更新 |

**校园地图**随应用安装和更新。从首次连接页或「更多 → 校园地图」进入，也可以点课程详情里的上课地点查找教室。加载时可先查地点目录。Android 在应用内看图，Windows 使用系统浏览器。

Windows 导出的课表和综测 Word 文件保存在 `jizhicha.exe` 旁的 `screen` 文件夹。

<details>
<summary>Windows 同时使用 FlClash 的 TUN 模式，校园网连接失败怎么办？</summary>

稽之查为学校网关的认证、数据连接和心跳选择可用的物理网卡。其他应用仍按系统原有路由联网。先保持 TUN 开启，确认 Wi-Fi 或有线网络可用，再连接校园网。切换 Wi-Fi 后请断开并重新连接。

如果仍然失败，请记下界面显示的失败阶段。可以暂时关闭 TUN 对比一次，然后恢复原设置。如果仅在开启 TUN 时失败，反馈时请附 FlClash 版本、网络类型和两次测试的结果，无需提供账号、密码或代理订阅。

</details>

## 数据与隐私

只想看界面时，Windows 可运行 `jizhicha.exe --demo` 直接打开[离线演示](jizhicha/tool/README.md#调试与脱敏)，无需登录。

登录信息由系统安全存储保护。课表和成绩另存于本机，使用共用电脑时请留意本地数据。检查更新会访问 GitHub。

地图无需登录或联网。打开时会尝试定位，「到这去」默认从我的位置出发。未授权定位也可以看图、手选起点。收藏和最近查看保存在本机，可在地图内清空。

遇到问题可以[提交 Issue](https://github.com/One-HuaJi/jizhicha/issues/new) 或[发送邮件](mailto:1410983@qq.com)。请写明应用版本、系统、设备架构和复现步骤。发截图或日志前，请遮住姓名、学号、课表、密码和登录凭据。

## 开发与维护

应用使用 Flutter 与 Dart 编写，通过 FFI 调用 Rust 校园加速器。可直接查看 [Flutter 源码](jizhicha/lib)、[Rust 源码](jizhicha/huse-vpn-next) 和[构建与发布检查](jizhicha/tool/README.md)。

```sh
git clone https://github.com/One-HuaJi/jizhicha.git
cd jizhicha/jizhicha
flutter pub get --enforce-lockfile
flutter test --no-pub
```

项目计划维护至 **2028 年下半年**，目前聚焦 Windows 和 Android，无 iOS 或 macOS 适配计划。后续计划包括继续完善综测自评流程和探索选课辅助。

---

© 2026 One-HuaJi · [MIT 许可](LICENSE)
