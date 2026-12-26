# 社区配置与本机取舍

[返回使用说明](../README.md) · [画质策略和性能](rendering.md) · [版本及散列](../tools/sources.json)

2026 年 12 月核对。目标是让 1080p 电影、剧集和动画在 4K 屏幕上按来源选择放大器，保留原生 HDR 的调色和节奏。配置项目用于挑选候选方案，最后依据本机能否解码、颜色是否正确、画面表现和实时余量取舍。

## 开播信息与即时调整

参考 [VisionMPV](https://github.com/sunweike/VisionMPV) 公开介绍里的实时调色、对照和音画校准，以及 [mpv-yaozhi](https://github.com/yaozhil/mpv-yaozhi) 的开播格式提示和 HDR 转 SDR 选择。这里使用 mpv 的实际视频、音轨和显示目标属性，沿用 Cinema 的 P 菜单与 F2 对照。格式相同的下一集不重复提醒，音频与字幕同步放在 Lllllvlv 的播放浮窗中。具体曲线和适用条件见[画质策略](rendering.md#本集的颜色和映射)。

## 主要参考配置

星标数为 12 月 18 日查看公开仓库时的约数，只用于说明调研范围。

| 项目 | 参考内容 | 本机采用方式 |
| --- | --- | --- |
| [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit) · 约 7.9k | [基础选项](https://github.com/hooke007/mpv_PlayKit/blob/lite/portable_config/mpv.conf)和 [GLSL 教程](https://github.com/hooke007/mpv_PlayKit/wiki/4_GLSL) | 采用分层的亮度与色度重建，按需使用 CfL、Krig 和 kSSIM |
| [dyphire/mpv-config](https://github.com/dyphire/mpv-config) · 约 2k | 条件预设与硬解兼容性 | 用解码前后分开的属性判断片源，避免把推理尺寸再次放大 |
| [mpv-AnimeJaNai](https://github.com/the-database/mpv-AnimeJaNai/releases/tag/3.13.0) · 约 840 | 动画模型与独立运行时 | 仅保留本机可实时运行的 720p SPAN。1080p 走实时着色器 |
| [Zabooby](https://github.com/Zabooby/mpv-config) · 约 590、[akFace](https://github.com/akFace/mpv.config) · 约 560 | 自动反交错、按需选算法、菜单交互 | 分开处理 1080i 和 1080p，直接显示当前能用的设置 |
| [classicjazz](https://github.com/classicjazz/mpv-config)、[noelsimbolon](https://github.com/noelsimbolon/mpv-config)、[Chinna95P](https://github.com/Chinna95P/mpv-anime-build) | 动态缩放、ArtCNN、动画识别 | 同时看实际显示区域和片源信息。类型不明确时允许用户纠正 |
| [HikigayaMan 定制](https://github.com/HikigayaMan/mpv-lazy-2026-custom) 与 [luoxue03 上游](https://github.com/luoxue03/mpv-lazy-2026-custom) | 外部播放、RIFE、Anime4K 和按功能组织的组件 | 使用便携推理、分级放大。进度、选集和媒体通信交给 Lllllvlv，避免多套脚本争用 |
| [mpv-Yaozhi](https://github.com/Yaozhil/mpv-Yaozhi) | 分开选择补帧与超分，兼顾实时性 | 先让出超分预算，再考虑退出 RIFE。不会为补帧把 4K HDR 降到 1080p |

交互还参考了 [IINA 快速设置](https://github.com/iina/iina/blob/develop/iina/QuickSettingViewController.swift)与 [uosc 的控制接口](https://github.com/tomasklaen/uosc)。保留一套主控制栏，画质抽屉仅在打开时接管方向键和鼠标。快捷键消息用开关图形、状态文字与当前算法说明结果。关闭后归还控件。按键设置不落盘。

## 2026 年 12 月 21 日补充验证

- [PlayKit Lite 的按键](https://github.com/hooke007/mpv_PlayKit/blob/lite/portable_config/input_uosc.conf#L63-L65)把处理后的截图和原尺寸截图分开，Cinema 加入 Ctrl+Alt+P，保留原本的两个截图键。[字幕目录](https://github.com/hooke007/mpv_PlayKit/blob/lite/portable_config/mpv.conf)补充单数 `sub`。只接管可能绕过画面保护或队列控制的默认键。
- 参考 [PlayKit 的条件预设](https://github.com/hooke007/mpv_PlayKit/blob/lite/portable_config/profiles.conf#L27-L39)、[dyphire 的播放策略](https://github.com/dyphire/mpv-config/blob/master/mpv.conf#L939-L968)和 [mpv-Yaozhi 的超分与补帧](https://github.com/Yaozhil/mpv-Yaozhi)。监视刷新率、有效播放速度，保留两个独立开关。高刷新率下选择较轻的放大器，默认保留原片帧率。
- [classicjazz](https://github.com/classicjazz/mpv-config#upscaling-strategy) 为不适合整倍放大的片源引入任意倍率的 RAVU Zoom。Cinema 从 [bjin 的固定提交](https://github.com/bjin/mpv-prescalers/blob/b3f0a59d68f33b7162051ea5970a5169558f0ea2/gather/ravu-zoom-ar-r3.hook)取得同类算法，针对常见的 1080p → 1440p 重新选范围并测量。
- [Nawid3333](https://github.com/Nawid3333/mpv-config#other-gpus-and-screens) 关注实际硬件、半帧时间预算和着色器预热。Cinema 用播放过程中的掉帧和余量决定是否恢复画质。重型自动方案和额外试升可以通过 [D3D11 无窗口输出](https://github.com/mpv-player/mpv/blob/afd386480c/DOCS/man/options.rst#L6496-L6502)与 [gpu-next 按需缓存](https://github.com/mpv-player/mpv/blob/afd386480c/video/out/gpu_next/video.c#L2182-L2215)提前准备。所有处理都在本机进行。

### 1080p 放到 1440p

沿用下文四个 [Xiph 测试序列](https://media.xiph.org/video/derf/)的 4K 首帧，用 spline 从原帧分别生成 1920×1080 输入和 2560×1440 参考。统一使用 BT.709 SDR、无抖动、高位深缩放截图。FFmpeg 转为有限范围 YUV444 后逐场景计算亮度指标，再取算术平均。

| 方案 | SSIM Y | PSNR Y / dB |
| --- | ---: | ---: |
| EWA LanczosSharp + Krig | 0.970039 | 40.3992 |
| RAVU Zoom AR R3 + CfL | 0.972672 | 40.6496 |
| FSRCNNX 8 + CfL | 0.972492 | 40.6904 |
| FSRCNNX 16 + CfL | 0.972061 | 40.7598 |
| ArtCNN C4F16 + CfL | 0.972793 | 40.6370 |

在这四张图上，RAVU Zoom 组合的两个指标逐张高于原方案。另用 1080p24 合成视频、D3D11 离屏输出做短时观察，本机两组新帧绘制均值之和分别约为 5.47 和 6.16 毫秒。选择它的理由是能直接匹配目标尺寸，在这次测试中兼顾了细节和开销。色度处理也有差别，四张静帧与单机短时测量无法代表所有运动镜头、片源和硬件。

## 近期讨论和验证

- 12 月 13 日 [Reddit 的 Vulkan 补帧讨论](https://www.reddit.com/r/mpv/comments/1yk2mq1/how_to_enable_mpvs_builtin_frame_generation_to/) 使用了另一份构建。[FFmpeg 上游有 fruc_vulkan](https://github.com/FFmpeg/FFmpeg/blob/master/libavfilter/vf_fruc_vulkan.c)，本机 12 月 10 日的锁定构建在 `mpv.com --no-config --vf=help` 中只有适用的 VapourSynth 和 D3D11 VPP 等接口，未列出这个滤镜。保留已验证的 D3D11 和 TensorRT 路径。AMD AMF 帧率转换不适合这台 NVIDIA 电脑。
- 11 月 21 日 [Reddit 的 libass 菜单与推理讨论](https://www.reddit.com/r/mpv/comments/1y1wqb8/built_a_custom_youtubestyle_libass_ui_for_my/) 与 10 月 22 日 [RIFE 实时预算讨论](https://www.reddit.com/r/mpv/comments/1xcjzlx/i_made_mpv_interpolate_24_fps_video_to_144_live/) 提供了按负载调节和状态反馈的线索。对照 [mpv 的 RTX 4060 Laptop 讨论](https://github.com/mpv-player/mpv/discussions/18682) 后，本机使用默认原帧率、可选两倍补帧。160 Hz 刷新率本身不能说明模型可以实时生成 160 fps。
- 贴吧里能核对的近期样本包括 [12 月 HLG 显示异常](https://tieba.baidu.com/p/11307726494)、[12 月的动态亮度方案](https://tieba.baidu.com/p/11285918916)和 [11 月 VFG 讨论](https://tieba.baidu.com/p/11235860977)。它们涉及不同播放器、驱动与屏幕。这里分别检查 HLG 输出、保护 HDR 亮度、限制模型适用范围。没有启用逐场景增亮，也没有据这些帖子推断存在公认的最佳懒人包。
- 硬件解码采用 `hwdec=auto`，沿用 [mpv 对 D3D11VA 的默认纹理处理](https://mpv.io/manual/master/#options-d3d11va-zero-copy)。不强制零拷贝，避免对带填充边缘的格式作额外假设。颜色依据 [mpv 输出提示说明](https://mpv.io/manual/master/#options-target-colorspace-hint-mode)、本版本的[轨道与视频属性](https://github.com/mpv-player/mpv/blob/afd386480c/player/command.c)和[色彩空间名称](https://github.com/mpv-player/mpv/blob/afd386480c/video/csputils.c)设置。

## 实拍、动画和噪声对照

12 月 20 日复核。用可重复的画面做同帧对比，再用连续视频检查播放负载。**以下数字用于选择默认方案，不能据此判断一部具体影片的母版质量。**

### 1080p 放回 4K

取 [Xiph 测试序列](https://media.xiph.org/video/derf/) 中 Old Town Cross、Crowd Run、Park Joy、Ducks Take Off 的 4K 首帧，生成较低分辨率的 8 位 BT.709 4∶2∶0 输入。统一用 gpu-next / D3D11，固定 SDR 输出、禁用抖动，不叠加字幕和菜单。对比 mpv 的缩放截图和对应的 4K 参考，经 FFmpeg 统一转到有限范围 YUV 4∶4∶4，逐张计算亮度 PSNR 与 SSIM，再按场景取算术平均。数值越高表示这一组画面越接近参考。

| 清晰 1080p 输入 | SSIM Y | PSNR Y / dB |
| --- | ---: | ---: |
| EWA 基础放大 | 0.8871 | 35.27 |
| NNEDI3 128 + CfL | 0.8868 | 35.27 |
| RAVU Lite R3 + CfL Lite | 0.8941 | 35.49 |
| FSRCNNX 8 + CfL Lite | 0.8985 | 35.75 |
| FSRCNNX 16 + CfL | 0.8984 | 35.86 |

[FSRCNNX 8 和 16](https://github.com/igv/FSRCNN-TensorFlow/releases/tag/1.1) 在这一组中非常接近。16 档在亮度 PSNR 上略高，作为常规帧率下的默认选择。8 档的优势是每帧耗时更低，适合 50 / 60 fps。两组搭配的色度算法也有差异。另取 [Blender 开放短片 HERO](https://studio.blender.org/projects/hero/) 五个不同时间的画面，736×414 放到 1472×828 时，FSRCNNX 16 的平均亮度 SSIM 为 0.9971，ArtCNN C4F16 + Krig 为 0.9964。高清原盘动画优先保留原有线条。

| 实拍放回 4K | EWA | 一次 FSRCNNX 16 | 先 16 后 8 两次放大 |
| --- | ---: | ---: | ---: |
| 清晰 720p | 0.8427 | 0.8558 | 0.8546 |
| 清晰 540p | 0.8000 | 0.8196 | 0.8183 |

表中为 SSIM Y。两次模型处理在这组画面上没有提供额外收益。另测重压缩的 720p 和 540p，基础 EWA 在 SSIM 上略占优，例如 720p 的 EWA 为 0.7692，局部修复加基础缩放约 0.7686，局部修复加 NNEDI3 约 0.7684。差异很小，不能把增加模型层数等同于还原纹理。

### 为什么按内容分开修复

用 FFmpeg 分别加入亮度 / 色度均匀噪声、近似高斯噪声，或用 x264 定量化压缩。关闭编码端去块滤波另作一组。表内是上面四组实拍的平均 SSIM Y。旧方案是 FSRCNNX 16 + CfL 与原先的轻度去色带。新方案使用局部修复、CfL 与较轻的去色带，高清真人采用更高的噪声门槛。两列分别表示低码率与极低码率用的处理。比较的是整套组合。

| 1080p 实拍条件 | 旧方案 | 修复 + NNEDI3 128 | 修复 + ArtCNN DN |
| --- | ---: | ---: | ---: |
| 轻微均匀噪声 | 0.8586 | 0.8585 | 0.8486 |
| 强均匀噪声 | 0.6882 | 0.8127 | 0.8125 |
| 近似高斯噪声 | 0.6506 | 0.8000 | 0.8038 |
| x264 QP 31 | 0.8163 | 0.8181 | 0.8169 |
| x264 QP 38 | 0.7625 | 0.7674 | 0.7673 |
| x264 QP 37，关闭去块 | 0.7684 | 0.7767 | 0.7778 |
| 干净画面误用修复 | 0.8983 | 0.8848 | 0.8598 |

干净片源误用重修复会损失细节。轻噪场景也未必提升，因此高码率、原盘和 10 位输入默认跳过修复。把高清真人局部降噪的起始门槛从约 1.25 提到 2.5 个 8 位码值，轻噪样本的 NNEDI3 组合从 0.8494 提升至 0.8585，强均匀噪声从 0.8137 略降至 0.8127。选择保留更多微弱纹理。

- 另用三组较小的实拍输入从 960×540 放回 1920×1080，强均匀噪声时旧方案 0.6527，局部修复 + NNEDI3 为 0.9280，局部修复 + ArtCNN DN 为 0.9363。标清保留原来的较低门槛。
- 五组 HERO 动画中，原来用 Anime4K Soft 修复再放大，改为局部修复、CfL 与 [Anime4K Upscale Denoise](https://github.com/bloc97/Anime4K/blob/master/md/GLSL_Instructions_Advanced.md)。强均匀噪声从 0.9091 提升至 0.9701，轻噪从 0.9824 到 0.9853，QP 31 从 0.9841 到 0.9881，QP 38 仅从 0.9762 到 0.9765。使用高清真人门槛会让动画轻噪成绩回落到 0.9773。单独改变去色带的阈值、半径和颗粒，对这一组的平均 SSIM 影响较小。
- 局部修复使用 [libplacebo 的参数化着色器](https://libplacebo.org/custom-shaders/) 和 [mpv 的选项接口](https://mpv.io/manual/master/#options-glsl-shader-opts)。部分静帧对照使用 D3D11 WARP。阈值筛选使用独立候选，正式配置使用同一份参数化着色器，输出末位可能因量化略有差异。所有实时耗时来自实际 GPU。

### 为什么原片对照不明显

F2 保持相同显示面积。四张清晰实拍在 1080p → 4K 时，自动放大和对照画面的平均亮度绝对差约为 0.92 至 1.03 个 8 位码值。平坦的动画样帧约为 0.13，原生 4K SDR 仅切换色度重建的一帧约为 0.05。这些数字描述变化的幅度，与清晰度提升多少是两回事。反复切换时核对了相同时间戳和恢复后的画面。4K HDR 保护状态下没有需要暂停的增强。

### 新版补帧与高刷新率

另外用 [zhongfly 的实验构建](https://github.com/zhongfly/mpv-winbuild/releases/tag/2026-12-18-af46702b05) 检查了 [mpv 的 motion 插值选项](https://github.com/mpv-player/mpv/blob/af46702b05/DOCS/man/options.rst)。[12 月 19 日构建](https://github.com/zhongfly/mpv-winbuild/releases/tag/2026-12-19-af46702b05) 标记的 mpv 提交相同。在本机 160 Hz 下，`interpolation=motion`、`motion-scale=0.5` 配合基础缩放，预热后两个约 9 秒区间可以正常运行。首次编译和叠加较重超分时却会错过刷新。FSRCNNX 16 组合有一段约 5.3 秒内新增 118 次延迟显示，普通渲染掉帧计数仍为零。保留当前版本及两种可选动态模式。

当前版本的 F8 使用 oversample。1080p NNEDI3 128 在约 5.2 秒内多出 120 次延迟显示，64 档约 7.7 秒新增 51 次，32 档约 8.2 秒新增 1 次。FSRCNNX 16 的一次观测约 5.2 秒新增 24 次，8 档约 7.7 秒没有新增。各段负载与长度不同，按高刷压力信号处理。自动方案在 F8 开启时给刷新合成预留时间，负载保护也检查显示延迟。

## 早期 1080p 合成图对照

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

- SGEDS 在强度 0.5、1 和 2 的检查里均未超过基线，移出默认链和安装清单。补帧时优先 [RAVU Lite AR](https://github.com/bjin/mpv-prescalers) 或轻量 [Anime4K](https://github.com/bloc97/Anime4K)。
- [ArtCNN](https://github.com/Artoriuz/ArtCNN) 的 C 系列面向实时播放。普通 C4F16 保留为手动选项，也适合部分 720p 动画的补帧组合。C4F32 在本机冷编译超过 5 分钟，[CuNNy SOFT](https://github.com/funnyplanter/CuNNy) 约 1 分钟，单图差异不足以支持增加启动开销。C4F16 的首次编译也可能需要数十秒，后续使用本机着色器缓存。
- 1080p 补帧叠加 ArtCNN C4F16 的一轮观察中出现新增丢帧，较重的 FSRCNNX 和 Anime4K VL 组合也曾触发保护。普通 1080p 动画补帧后改用 L 档，需要保留细节的高清片用 RAVU。720p 有更多余量，符合条件时补帧仍可保留 ArtCNN。

播放器采用 [shinchiro Windows 构建](https://github.com/shinchiro/mpv-winbuild-cmake/releases/tag/20261210)，还使用 [thumbfast](https://github.com/po5/thumbfast)、[FSRCNNX](https://github.com/igv/FSRCNN-TensorFlow)、[NNEDI3](https://github.com/bjin/mpv-prescalers) 等项目。依赖的固定来源见[安装清单](../tools/sources.json)，各自适用上游许可证。
