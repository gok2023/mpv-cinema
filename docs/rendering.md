# 播放器怎样选择画质

[返回使用说明](../README.md)　·　[判断片源](../portable_config/cinema/renderer.lua)　·　[应用参数与负载保护](../portable_config/scripts/cinema.lua)　·　[查看播放信息](../portable_config/cinema/hud.lua)

按 **F3** 或 **F4** 选真人或动漫，连播时只保留这一选择。缩放方向、滤镜、去色带、硬件解码和负载级别会重新判断。按 **F9** 看当前选择的依据。想比较一处纹理时，暂停在同一帧，按 **F2** 看原片，再按 **F3** 或 **F4** 恢复自动。GPU 耗时要在继续播放几秒后再读。

## 优先保护 HDR

首先读取解码后、加滤镜前的视频参数。PQ、HLG、可识别的 Dolby Vision、BT.2020 和 P3 都跳过附加着色器、去色带、时域混合、RTX 视频增强和 AI。保留解码、色度采样转换、显示区域需要的缩放、输出量化与必要的色彩管理。

当片源和渲染目标都为 BT.2020 / PQ，且没有检测到 Dolby Vision 时，改用 `target-colorspace-hint-mode=source`、`hdr-compute-peak=no`、`gamut-mapping-mode=clip`。这条路径避免按逐帧测得的峰值重调亮度，也避免在相同色域内额外压缩颜色。其他输出使用 `target` 与自动映射，包括在 SDR 输出上播放 HDR。换片或改变显示目标时重新判断。详见 [mpv 色彩空间提示](https://mpv.io/manual/master/#options-target-colorspace-hint-mode)。

| 4K HEVC Main 10 自制样片 | 母版峰值 | MaxCLL | MaxFALL |
| --- | ---: | ---: | ---: |
| 片源静态信息 | 4000 | 2800 | 460 |
| 原先按显示目标输出 | 1015 | 1015 | 0 |
| 切换为源元数据后 | 4000 | 2800 | 460 |

单位为 cd/m²。mpv 报告的输出是 3840×2160、RGB10A2、BT.2020 / PQ，渲染步骤里没有额外的色调映射和感知色域压缩。模拟 SDR 输出时能恢复色调映射。**验证到 mpv 的输出参数为止。** 色度上采样、YUV 到 RGB 转换和量化依然存在，母版原色坐标也可能发生舍入。Windows、驱动和显示器内部仍可能处理信号。未验证面板实测亮度、HDR10+ 动态元数据或 Dolby Vision 双层增强信息的透传。

## SDR 自动选择

以视频实际占用的窗口区域分别计算横向和纵向比例，扣除窗口黑边，考虑裁剪与旋转。取两轴较小的倍率判断能否放大，取较大的倍率判断能否缩小。画面里已经编码进去的黑边视为原图的一部分。需旋转 90° 或 270° 的视频、RGB 图像等采用基础路径。以下是自动模式的常见选择。

| 条件 | 主要处理 | 取舍 |
| --- | --- | --- |
| 真人高清，大幅放大 | NNEDI3 8×4，配 CfL Prediction RT | 25.1 fps 及以下用 128 个神经元，至 32 fps 先用 64。恰好 2 倍时保留末级采样校正半像素偏移 |
| 真人低码率，或不超过 1280×720 | FSRCNNX ×2 16，配 CfL Prediction RT | 只用一套亮度放大器，余下倍率交给 mpv |
| 动漫高清，大幅放大 | Anime4K CNN ×2，配 KrigBilateral | 25.1 fps 及以下用 UL，至 32 fps 先用 VL |
| 动漫低码率或高度不超过 576 | Clamp Highlights → Restore CNN Soft VL → Upscale CNN VL | 先限制亮边，避免一律强化轮廓 |
| 轻度放大，或超过 32 fps | EWA LanczosSharp，在 1.08 倍以上且不超过 65 fps 时可加 SGEDS | SGEDS 强度 2。高帧率优先 CfL Lite |
| 双轴都缩到 95% 以下 | 线性光 Hermite，可加 kSSIM | kSSIM 限常规帧率、分辨率不超过 4096×2304 的素材 |
| 原尺寸 | 保留原始亮度分辨率 | 在常规帧率下对适合的色度子采样格式用 KrigBilateral。4∶4∶4 无需色度重建 |

前四项要求双轴都至少放大 1.45 倍，输入不超过 1920×1080、逐行、有效帧率 10 至 32 fps。倍速会改变估算负载。隔行信号由 mpv 自动反交错，25i 样片实测输出约 50 fps。没有检测到帧率时使用较轻的路径。硬解由 `hwdec=auto` 选择，本机的 H.264、HEVC Main 10 与 AV1 10 位样片走 D3D11VA，硬解不支持的 H.264 4∶4∶4 样片回到软件解码。

### 怎么估计压缩程度

优先采用视频轨声明的平均码率，缺失时用完整文件大小除以时长估算。后者会包含音轨和附件，可能高估视频码率。两者都缺失时不自动去色带。F9 中随场景变化的瞬时码率只供参考。

对 8 位 4∶2∶0、360 至 1080 行、宽度不超过 1920 的常规视频，用以下经验值作为低码率参考。实际码率低于参考值的 55% 记为极低。编码系数按 H.264 等 1、HEVC 0.65、AV1 0.55、VP9 0.72、MPEG-2 1.5 估计。这些数字用于保守地选择处理强度，无法识别真实纹理、胶片颗粒或转码次数。

```text
参考码率 = 3 Mb/s × 编码系数 × √(宽 × 高 / (1920 × 1080) × fps / 24)
```

只有自动模式下放大的低码率 SDR，且未反交错、有效帧率不超过 32 fps、没有触发降档时，才自动开去色带。10 位片源和普通高码率片源默认关闭。**F10** 切换本集，**Ctrl+F10** 交回自动判断。

| 用途 | 迭代次数 | 阈值 | 半径 | 颗粒 |
| --- | ---: | ---: | ---: | ---: |
| 真人 | 1 | 24 | 14 | 8 |
| 动漫 | 1 | 28 | 16 | 6 |
| 极低码率动漫 | 2 | 32 | 18 | 8 |
| 手动轻度 | 1 | 32 | 16 | 12 |

## 什么时候会自动升降档

每两秒读一次渲染丢帧与解码丢帧的合计增量。暂停、拖动进度、等待网络缓存及倍速时重置观察，首次读数仅作为基准。HDR 保护路径不参与调档。

- 连续两次每次新增至少 3 帧丢帧，切到轻量处理。真人高清降至 NNEDI3 32，动漫改用 CNN L，色度优先 CfL Lite。持续过载再退至基础缩放。独立视频处理器过载时直接退出。触发保护后，当前这一集内不会自动反复升档，重新选模式或换集可重新评估。
- 超过 25.1 且不超过 32 fps的常规高清自动预设有一次试升档机会。要求未开时域混合，连续三次没有新增掉帧，音画偏差不超过 35 ms，渲染统计有至少 48 个样本且新帧绘制耗时低于帧预算的 42%。符合时 NNEDI3 64 可升至 128，Anime4K VL 可升至 UL。
- AI 还有两项检查。持续无法确认补帧帧率或放大尺寸时退出，持续音画偏差超过 120 ms 时也会降档。F9 里的 GPU 时间来自 `vo-passes/fresh`，只包含渲染阶段，不含解码、VapourSynth 推理和独立视频处理器。短时卡顿和磁盘、网络瓶颈无法靠调低着色器全部解决。

## 动态与 AI

**F8** 使用显示同步和 `oversample` 时域混合。**Ctrl+F8** 调用 RIFE 生成中间帧。两者都默认关闭。每次切集清除本集的独立处理，**F3** 或 **F4** 也可以直接恢复自动。RIFE、AnimeJaNai 和 RTX 视频 HDR 分别使用独立路径，避免与其他重型放大器叠加。

- **RIFE** 只处理原速、逐行、20 至 25.1 fps、BT.709 有限范围 4∶2∶0 SDR。宽度为 1920 的常规宽银幕和 1080p 使用 4.6，宽度为 1280 的同类画面使用 4.15 Lite。补齐到引擎尺寸，生成中间帧后裁回原画面，原帧直接保留。相邻帧亮度平均绝对差为 0 或达到 0.12 时重复前一帧。这个简单的切镜判断可能漏过亮度相近的切镜，也可能跳过快速运动或闪光。
- **AnimeJaNai HD 3.1 Performance** 通过 **Ctrl+F4** 打开。沿用上述信号和速度限制，并要求 1280×720 和足够的放大空间。SPAN 先输出 2560×1440、YUV 4∶4∶4 10 位，再交给 mpv 适配屏幕。1080p 直接放大到 4K 的同类模型在本机一次 12 秒试播中音画偏差达到约 4.2 秒，因此未部署这一档。
- **F7** 请求 RTX 视频超分。**Ctrl+F7** 在符合条件的 SDR 上请求 NVIDIA 视频 HDR，放大倍率足够时也会请求视频超分。依赖原生 D3D11VA 与驱动支持，HDR 处理还要求 PQ 输出。脚本检查滤镜输出是否进入 PQ，不能据此证明驱动的每个增强算法都工作。对原生 HDR 片源不开放这些操作。

[AI 控制脚本](../portable_config/cinema/inference.lua)按需载入同目录的便携运行时，[推理脚本](../portable_config/cinema/infer.vpy)使用预先在本机生成的三个 FP16 引擎。采用嵌入式 Python、[VapourSynth R79](https://github.com/vapoursynth/vapoursynth/releases/tag/R79) 与 [vs-mlrt 15.16](https://github.com/AmusementClub/vs-mlrt/releases/tag/v15.16)。本次所用 vstrt 插件依赖较早的接口，试用 R82 未能正常加载它。基础播放器无需 Python。

## 2026 年 12 月的实机验证

RTX 4060 Laptop 8 GB，3840×2160 高刷新率屏幕，Windows HDR，D3D11 和 gpu-next。下表是自制短片预热后的样本，23.976 fps 每帧预算约 41.7 ms。取同一轮实测的新帧渲染时间，硬件频率、驱动、片源与后台负载都会影响结果。

| 输入与目标 | 生效处理 | 约每帧耗时 | 预热后观察区间新增丢帧 |
| --- | --- | ---: | ---: |
| 1080p 真人模式 → 4K | NNEDI3 128 + CfL | 29.6 ms | 0 |
| 1080p 动漫模式 → 4K | Anime4K UL + KrigBilateral | 14.8 ms | 0 |
| 4K HDR10 → 4K HDR | 源元数据保护 | 4.2 ms | 0 |

- 在受控负载下观察到 29.97 fps 的真人模式从 NNEDI3 64 退到 32，丢帧计数随后稳定。另一段 29.97 fps 动漫从 VL 升至 UL，绘制耗时约从 8.7 增至 15.5 ms，观察区间无新增丢帧。
- RIFE 实测 1080p 23.976 → 47.952 fps、720p 24 → 48 fps。使用亮度阶梯短片核对了保留原帧、中间帧、明显切镜处的重复帧以及时间戳。切换模型或首次编译着色器时有过瞬时丢帧。短片结果不能保证长片全程零丢帧。
- 使用 Lllllvlv 的播放器会话和媒体代理代码核对了实际扫描入口、起播位置、音轨和字幕、预览、前后切集、进度读取、自然连播及退出。连播期间 F9 可以重复开关，SDR 切到 HDR 后会移除增强。未使用私人影视库或在线账号做整片验收。
- 基础安装从空缓存重建过。AI 引擎在本机分别编译，随后通过安装助手的本地引擎入口验证了解压、部署和实播。没有重复执行从下载到全部重新编译的整条 `-WithAI` 流程。

## 参考项目与取舍

1. [HikigayaMan 的外部播放定制](https://github.com/HikigayaMan/mpv-lazy-2026-custom)、[上游 luoxue03](https://github.com/luoxue03/mpv-lazy-2026-custom) 和 [mpv_PlayKit 的 GLSL 文档](https://github.com/hooke007/mpv_PlayKit/wiki/4_GLSL) 提供了分开组织基础配置、预设和 AI 的思路。这里让 Lllllvlv 管理播放队列和进度，避免再装第二套接管脚本。
2. 菜单、预设与切换方式还参考了 [akFace](https://github.com/akFace/mpv.config/releases/tag/v1.9.34)、[mpv-Yaozhi](https://github.com/Yaozhil/mpv-Yaozhi)、[dyphire](https://github.com/dyphire/mpv-config)、[mpv_fruit](https://github.com/redomCL/mpv_fruit) 和 [Nawid3333](https://github.com/Nawid3333/mpv-config)。本项目的 Lua 控制逻辑独立维护。
3. 补帧方案对照了 [mpv 的 4060 Laptop 实测讨论](https://github.com/mpv-player/mpv/discussions/18682)、[AnimeJaNai 3.13.0](https://github.com/the-database/mpv-AnimeJaNai/releases/tag/3.13.0)、[Frelio](https://github.com/kuuhaku1314/Frelio/releases/tag/v0.3.1) 和 [NVIDIA VFG 接口](https://docs.nvidia.com/maxine/vfx/latest/Filters/VideoFrameGeneration.html)。本构建没有可用的 `fruc_vulkan`，因此提供实测可用的 RIFE 路径。
4. 近期社区反馈用于选择验证项目。[11 月的 VFG 讨论](https://tieba.baidu.com/p/11235860977)涉及其他播放器和驱动组合，不能据此推断 mpv 兼容性。[12 月的动态亮度方案](https://tieba.baidu.com/p/11285918916)会随画面调节亮度等参数，出于保留原片调色的考虑未采用。没有把任何一套懒人包的默认参数当作通用最优值。

核心使用 [shinchiro Windows 构建](https://github.com/shinchiro/mpv-winbuild-cmake/releases/tag/20261210)。[uosc](https://github.com/tomasklaen/uosc) 提供中文操作界面，[thumbfast](https://github.com/po5/thumbfast) 提供预览。着色器来自 [NNEDI3](https://github.com/bjin/mpv-prescalers)、[FSRCNNX](https://github.com/igv/FSRCNN-TensorFlow)、[Anime4K](https://github.com/bloc97/Anime4K) 和 [mpv_PlayKit](https://github.com/hooke007/mpv_PlayKit)。第三方组件由安装脚本从[所列来源](../tools/sources.json)下载，各自适用上游许可证。
