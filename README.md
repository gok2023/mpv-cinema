# mpv Cinema

面向 Windows 4K 显示器的便携 mpv 配置。可独立打开视频，也可由 [Lllllvlv](https://github.com/gok2023/Lllllvlv) 经 JSON IPC 管理播放。

**初次使用保持自动匹配即可。** 播放时按 `P` 选择画质，按 `F9` 确认实际启用的处理。想和原片比较时按 `F2`，再按 `F1` 恢复自动。

![画质与动态菜单](docs/menu.png)

## 开始播放

已有完整便携目录时，直接运行目录根部的 `mpv.exe`。在 Lllllvlv 的「设置 → 播放器」中，重新扫描并选择 **mpv**。如果目录不在扫描范围内，点 **mpv** 那行的文件夹图标，指定 `mpv.exe`。选择内置类型即可获得 IPC，普通自定义 URL 启动方式没有完整的队列与进度控制。

### 从仓库重建

需要支持 x86-64-v3 的处理器、Windows 64 位、D3D11、PowerShell 和 [7-Zip](https://www.7-zip.org/)。在空目录的父目录运行以下命令。

```powershell
git clone https://github.com/gok2023/mpv-cinema.git
Set-Location mpv-cinema
.\tools\install.ps1
.\mpv.exe
```

7-Zip 安装在其他位置时，用 `-SevenZip` 传入 `7z.exe` 的完整路径。下载也可以通过 GitHub 的 Code → Download ZIP 完成，解压后在项目根目录执行安装脚本。

安装程序从[版本清单](tools/sources.json)列出的上游下载，每个文件都要通过 SHA-256 校验。它只部署运行文件，不注册文件关联，不写系统 PATH。配置、缓存和截图都放在 `portable_config` 下。关闭这个版本的 mpv 后，可以用 `git pull --ff-only` 更新，再执行 `.\tools\install.ps1`。保留已有个人修改，先处理 Git 提示的本地差异。

## 根据画面选择处理

| 快捷键 | 模式 | 适合的画面 |
| --- | --- | --- |
| F1 | 自动匹配 | 按源分辨率、实际放大倍率、帧率、色域和明确的动漫标记选择 |
| F2 | 原片 | 使用 mpv 的高质量缩放，关闭额外超分。保留色彩管理 |
| F3 | 电影 | NNEDI3 放大，适合 1080p 真人电影及高质量剧集 |
| F4 | 动漫 | Anime4K CNN x2 L，保留线条，优先试这一档 |
| F5 | 线条修复 | 限制边缘亮斑、柔和修复、CNN x2 M 放大。适合偏软的动画 |
| F6 | 网剧 | FSRCNNX x2 16，适合低分辨率或压缩片源 |
| F7 | NVIDIA 视频超分 | 通过 D3D11 视频处理器请求 RTX VSR，需兼容显卡、驱动和原生 D3D11 硬解 |
| F8 | 平滑动态 | 切换显示同步与时域混合。默认关闭，适合试看片中缓慢横移的镜头 |
| F9 | 播放信息 | 查看当前模式、输入与输出、解码器、音频、丢帧、缓冲 |
| F10 | 轻度去色带 | 仅当前文件生效。天空或暗面出现色阶时打开，胶片颗粒明显时慎用 |

**自动匹配的边界**

- HDR、BT.2020、超过 1920×1080 的片源和实际放大不足 1.45 倍的画面使用基础渲染。手动选中的超分会等到适用的画面再生效。一个时刻只启用一组超分。
- 自动模式下，超过 32 fps 时保留基础渲染。符合放大条件时，标题或类型含“动漫”“番剧”或独立单词 Anime 时使用 F4，其他 720p 及以下使用 F6，常见 1080p 使用 F3。代理链接通常没有内容分类，未标注的番剧按一次 F4 即可沿用到本次队列结束。
- 全屏、缩放和换集时重新判断。正常原速播放中连续两个采样区间都出现明显掉帧时，退回基础渲染。手动再选一次可以重试。显卡驱动更新后着色器首次编译可能引入短暂停顿。
- 默认保留影片的帧率、颗粒和色彩。F8 使用 mpv 的 `display-resample` 和 `oversample`，没有运行运动估计模型。F2 只切换缩放，F8 和 F10 可以独立关闭。
- 由 Windows 管理 HDR 开关，播放器不切换系统刷新率。HDR 桌面上播放 SDR 时，F9 可能同时显示 SDR 输入与 PQ 输出，这是针对显示目标的色彩转换。没有全局强制 SDR 增亮、固定亮度上限或叠加锐化。显示屏的硬件能力仍决定最终表现。

## 控制与字幕

| 操作 | 功能 |
| --- | --- |
| 右键 / P | 主菜单 / 画质与动态 |
| 单击或空格 / 双击或 F11 | 暂停继续 / 切换全屏 |
| 左右方向键 / Ctrl 加左右 | 前后 5 秒 / 30 秒 |
| L / PageUp / PageDown | 选集 / 上一集 / 下一集 |
| A / S / C | 音轨 / 字幕 / 章节 |
| V / Z / X | 显隐字幕 / 提前 0.1 秒 / 延后 0.1 秒 |
| Ctrl 加上下 / Alt 加上下 | 调整文字字幕大小 / 位置 |
| Ctrl+A / Ctrl+S | 选择音频设备 / 加载外部字幕 |
| [ / ] / Backspace | 减速 / 加速 / 原速 |
| Ctrl+P / Alt+P | 含字幕截图 / 仅视频截图，保存在 `portable_config/screenshots` |
| I / Q | 详细统计 / 退出 |

保留 ASS 排版和特效。普通文本字幕优先中文。图像字幕、带固定位置的特效字幕不一定响应字号或位置调节。

Lllllvlv 负责全屏启动、轨道参数、续播、连播和观看进度。播放器不写观看历史，不自动扫描同目录，也不在选集菜单中提供删除或重排。未打开且没有标题的代理地址用队列序号显示。进度条预览由 thumbfast 在悬停时启动，会发起额外的媒体读取，空闲 12 秒后释放进程。网络存储响应较慢时，可在 [thumbfast.conf](portable_config/script-opts/thumbfast.conf) 中将 `network` 改为 `no`。

## 维护与参考

- [mpv 渲染与色彩管理](https://mpv.io/manual/master/#options-target-colorspace-hint) · [Windows 构建来源](https://mpv.io/installation/) · [shinchiro](https://github.com/shinchiro/mpv-winbuild-cmake)
- [uosc](https://github.com/tomasklaen/uosc) 提供中文界面与菜单，[thumbfast](https://github.com/po5/thumbfast) 提供预览。
- [NNEDI3](https://github.com/bjin/mpv-prescalers) · [FSRCNNX](https://github.com/igv/FSRCNN-TensorFlow) · [Anime4K](https://github.com/bloc97/Anime4K) 提供可选着色器。第三方组件由安装脚本从原项目获取，各自适用上游许可证。
- 配置组织、自动切换与菜单设计参考了 [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit)、[dyphire](https://github.com/dyphire/mpv-config)、[akFace](https://github.com/akFace/mpv.config)、[mpv-Yaozhi](https://github.com/Yaozhil/mpv-Yaozhi) 和 [Nawid3333](https://github.com/Nawid3333/mpv-config)。本项目的[播放脚本](portable_config/scripts/cinema.lua)独立维护。
