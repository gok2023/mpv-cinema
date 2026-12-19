# 社区配置与本机取舍

[返回使用说明](../README.md) · [画质策略和性能](rendering.md) · [版本及散列](../tools/sources.json)

2026 年 12 月核对。目标是让 1080p 电影、剧集和动画在 4K 屏幕上按来源选择放大器，保留原生 HDR 的调色和节奏。配置项目用于挑选候选方案，最后依据本机能否解码、颜色是否正确、画面表现和实时余量取舍。

## 主要参考配置

星标数为 12 月 18 日查看公开仓库时的约数，只用于说明调研范围。

| 项目 | 参考内容 | 本机采用方式 |
| --- | --- | --- |
| [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit) · 约 7.9k | [基础选项](https://github.com/hooke007/mpv_PlayKit/blob/master/portable_config/mpv.conf)和 [GLSL 教程](https://github.com/hooke007/mpv_PlayKit/wiki/4_GLSL) | 采用分层的亮度与色度重建，按需使用 CfL、Krig 和 kSSIM |
| [dyphire/mpv-config](https://github.com/dyphire/mpv-config) · 约 2k | 条件预设与硬解兼容性 | 用解码前后分开的属性判断片源，避免把推理尺寸再次放大 |
| [mpv-AnimeJaNai](https://github.com/the-database/mpv-AnimeJaNai/releases/tag/3.13.0) · 约 840 | 动画模型与独立运行时 | 仅保留本机可实时运行的 720p SPAN。1080p 走实时着色器 |
| [Zabooby](https://github.com/Zabooby/mpv-config) · 约 590、[akFace](https://github.com/akFace/mpv.config) · 约 560 | 自动反交错、按需选算法、菜单交互 | 分开处理 1080i 和 1080p，直接显示当前能用的设置 |
| [classicjazz](https://github.com/classicjazz/mpv-config)、[noelsimbolon](https://github.com/noelsimbolon/mpv-config)、[Chinna95P](https://github.com/Chinna95P/mpv-anime-build) | 动态缩放、ArtCNN、动画识别 | 同时看实际显示区域和片源信息。类型不明确时允许用户纠正 |
| [HikigayaMan 定制](https://github.com/HikigayaMan/mpv-lazy-2026-custom) 与 [luoxue03 上游](https://github.com/luoxue03/mpv-lazy-2026-custom) | 外部播放、RIFE、Anime4K 和按功能组织的组件 | 使用便携推理、分级放大。进度、选集和媒体通信交给 Lllllvlv，避免多套脚本争用 |
| [mpv-Yaozhi](https://github.com/Yaozhil/mpv-Yaozhi) | 分开选择补帧与超分，兼顾实时性 | 先让出超分预算，再考虑退出 RIFE。不会为补帧把 4K HDR 降到 1080p |

交互还参考了 [IINA 快速设置](https://github.com/iina/iina/blob/develop/iina/QuickSettingViewController.swift)与 [uosc 的控制接口](https://github.com/tomasklaen/uosc)。保留一套主控制栏，画质抽屉仅在打开时接管方向键和鼠标。快捷键消息用开关图形、状态文字与当前算法说明结果。关闭后归还控件。按键设置不落盘。

## 近期讨论和验证

- 12 月 13 日 [Reddit 的 Vulkan 补帧讨论](https://www.reddit.com/r/mpv/comments/1yk2mq1/how_to_enable_mpvs_builtin_frame_generation_to/) 使用了另一份构建。[FFmpeg 上游有 fruc_vulkan](https://github.com/FFmpeg/FFmpeg/blob/master/libavfilter/vf_fruc_vulkan.c)，本机 12 月 10 日的锁定构建在 `mpv.com --no-config --vf=help` 中只有适用的 VapourSynth 和 D3D11 VPP 等接口，未列出这个滤镜。保留已验证的 D3D11 和 TensorRT 路径。AMD AMF 帧率转换不适合这台 NVIDIA 电脑。
- 11 月 21 日 [Reddit 的 libass 菜单与推理讨论](https://www.reddit.com/r/mpv/comments/1y1wqb8/built_a_custom_youtubestyle_libass_ui_for_my/) 与 10 月 22 日 [RIFE 实时预算讨论](https://www.reddit.com/r/mpv/comments/1xcjzlx/i_made_mpv_interpolate_24_fps_video_to_144_live/) 提供了按负载调节和状态反馈的线索。对照 [mpv 的 RTX 4060 Laptop 讨论](https://github.com/mpv-player/mpv/discussions/18682) 后，本机使用默认原帧率、可选两倍补帧。160 Hz 刷新率本身不能说明模型可以实时生成 160 fps。
- 贴吧里能核对的近期样本包括 [12 月 HLG 显示异常](https://tieba.baidu.com/p/11307726494)、[12 月的动态亮度方案](https://tieba.baidu.com/p/11285918916)和 [11 月 VFG 讨论](https://tieba.baidu.com/p/11235860977)。它们涉及不同播放器、驱动与屏幕。这里分别检查 HLG 输出、保护 HDR 亮度、限制模型适用范围。没有启用逐场景增亮，也没有据这些帖子推断存在公认的最佳懒人包。
- 硬件解码采用 `hwdec=auto`，沿用 [mpv 对 D3D11VA 的默认纹理处理](https://mpv.io/manual/master/#options-d3d11va-zero-copy)。不强制零拷贝，避免对带填充边缘的格式作额外假设。颜色依据 [mpv 输出提示说明](https://mpv.io/manual/master/#options-target-colorspace-hint-mode)、本版本的[轨道与视频属性](https://github.com/mpv-player/mpv/blob/afd386480c/player/command.c)和[色彩空间名称](https://github.com/mpv-player/mpv/blob/afd386480c/video/csputils.c)设置。

## 1080p 放大对照

自制一张 3840×2160 合成图，含高反差边缘、小字和细格。用 spline 缩成 1920×1080 并无损保存。在统一 SDR 目标、相同窗口尺寸、无字幕和无抖动条件下，比较 mpv 渲染后的 4K 输出与原始 4K 参考。下表为亮度分量。对比思路参考 [Artoriuz 的放大评测](https://artoriuz.github.io/blog/mpv_upscaling.html)。

| 放大与色度组合 | SSIM Y | PSNR Y / dB |
| --- | ---: | ---: |
| EWA 基线 | 0.9532 | 34.24 |
| EWA + CfL Lite | 0.9554 | 34.35 |
| QCOM SGEDS 强度 2 + CfL Lite | 0.9222 | 32.12 |
| NNEDI3 128 + CfL | 0.9632 | 35.23 |
| FSRCNNX 16 + CfL | 0.9696 | 34.48 |
| RAVU Lite AR R3 + CfL Lite | 0.9621 | 34.93 |
| RAVU Zoom R3 | 0.9592 | 34.74 |
| Anime4K UL + KrigBilateral | 0.9622 | 35.15 |
| Anime4K L + CfL Lite | 0.9623 | 34.93 |
| ArtCNN C4F16 + KrigBilateral | 0.9618 | 34.86 |
| ArtCNN C4F32 + KrigBilateral | 0.9609 | 34.74 |
| CuNNy 4×24 SOFT + KrigBilateral | 0.9624 | 35.27 |

这只是一张合成图，指标无法衡量整部影片的颗粒、运动稳定性、画风和主观偏好。不同组合还使用了不同色度处理。这里只用它排查明显异常，再结合帧耗时与原片对照选择。

- SGEDS 在强度 0.5、1 和 2 的检查里均未超过基线，移出默认链和安装清单。高帧率或补帧时优先 [RAVU Lite AR](https://github.com/bjin/mpv-prescalers) 或轻量 [Anime4K](https://github.com/bloc97/Anime4K)。
- [ArtCNN](https://github.com/Artoriuz/ArtCNN) 的 C 系列面向实时播放。高清动画选普通 C4F16，避免默认套用降噪或风格修复。C4F32 在本机冷编译超过 5 分钟，[CuNNy SOFT](https://github.com/funnyplanter/CuNNy) 约 1 分钟，单图差异不足以支持增加启动开销。C4F16 的首次编译也可能需要数十秒，后续使用本机着色器缓存。
- 1080p 补帧叠加 ArtCNN C4F16 的一轮观察中出现新增丢帧，较重的 FSRCNNX 和 Anime4K VL 组合也曾触发保护。常规 1080p 动画可以用 ArtCNN，补帧后改用 L 档。720p 有更多余量，符合条件时补帧仍可保留 ArtCNN。

播放器采用 [shinchiro Windows 构建](https://github.com/shinchiro/mpv-winbuild-cmake/releases/tag/20261210)，还使用 [thumbfast](https://github.com/po5/thumbfast)、[FSRCNNX](https://github.com/igv/FSRCNN-TensorFlow)、[NNEDI3](https://github.com/bjin/mpv-prescalers) 等项目。依赖的固定来源见[安装清单](../tools/sources.json)，各自适用上游许可证。
