<h1 align="center">
	<img src="assets\ic_launcher.png" style="zoom: 33%;" />
</h1>


<p align="center">
  <img src="https://skills.syvixor.com/api/icons?perline=15&i=flutter,dart,materialdesign,android,windows,apple"/>
</p>

<p align="center">
  <img alt="GitHub License" src="https://img.shields.io/github/license/caolib/kira">
  <img alt="GitHub Issues or Pull Requests" src="https://img.shields.io/github/issues/caolib/kira">
  <img src="https://img.shields.io/github/stars/caolib/kira" alt="Stars"/>
  <img src="https://img.shields.io/github/downloads/caolib/kira/latest/total">
  <a href="https://qm.qq.com/q/rezw7xWuK4"><img src="https://img.shields.io/badge/1群-white?logo=QQ" alt="QQ Group"/></a>
  <a href="https://qm.qq.com/q/AHEQsmL4cw"><img src="https://img.shields.io/badge/2群-white?logo=QQ" alt="QQ Group"/></a>
</p>


## 简介

一个拷贝漫画、热辣漫画的第三方客户端，支持漫画、轻小说（本分支专注 Android `arm64-v8a` 单一版本维护与发布）

### 特色阅读增强

- **双页页面布局与拼页**：翻页模式支持「单页 / 双页 / 自动」三档布局（双页任意横屏生效，自动在大屏横屏自动切换），横图/跨页原图自动独占单页，双页竖图贴合书脊并遵循 LTR / RTL 阅读方向；内置全局「每章首张单页」开关与顶栏一键错位拼页纠偏。
- **翻页独立章末页与平滑交互**：翻页模式最后一页漫画满屏居中显示，向后再翻进入独立章末过渡页；阅读页支持双击平滑缩放到 `1.75×`（与长按放大倍率一致）及再次双击平滑复位 `1.0×`，退出画质预览自动复位缩放；默认关闭双击进查看器防误触（设置可重新开启），顶栏提供显式「查看原图」入口（双页支持选左/右页），查看器支持「增强后 / 原图」切换与无损保存增强图。
- **三层混合画质增强与全局多话离线超分队列**：
  - **GPU 边缘锐化**：基于 Flutter Fragment Shader 的邻域亮度防光晕锐化，支持 0–100%（5% 一档）调节。
  - **离线快速增强（1× 修复 / 2× 超分，Android Vulkan）**：原生 Android Vulkan Compute 引擎（KAKV v1/v2），随包内置上游 MIT 协议 [Anime4K](https://github.com/bloc97/Anime4K) 1× `Restore / RestoreSoft`（`S / M / L / VL / UL` 五档）与 2× 去噪超分（`M / L`），以及 MIT 协议 [ArtCNN](https://github.com/Artoriuz/ArtCNN) 2× 清晰/去噪模型，支持磁盘持久化 `VkPipelineCache`、动态大分块单 FFI 整图推理与退后台显存轻裁剪。
  - **AI 高质量 2× 超分（Android ncnn）**：集成 `Tencent/ncnn` 引擎（Vulkan GPU 持久分配器复用、CPU 自动兜底、OOM 自动半减 Tile 防闪退），支持 4 款精选 2× 模型（Real-ESRGAN Compact、Real-CUGAN Pro/SE）按需镜像下载与 SHA-256 校验，亦支持导入自定义 `.param/.bin` 模型。
  - **三级重叠流水线、智能高速缓存与真后台保活队列**：采用「预解码 ‖ GPU 推理 ‖ 异步编码落盘」三级并行流水线与独立编解码线程池，提供三档推理性能（均衡 / 高性能 / 旗舰极速）与智能落盘格式（默认不透明硬件 `JPEG q=92`、含透明自动 `WebP`，可切纯 `WebP`）；命中缓存首帧 `0 ms` 直出并支持跨档位复用与已下载章节免淘汰保护；「下载中心 → 队列」内置前台服务保活诊断（一键开启通知权限/关闭电池优化、通知栏快捷暂停）、超分耗时/原生崩溃留痕诊断与队列页可选亮屏。
- **双设备离线漫画与超分缓存无缝迁移（`.kirapack`）**：「我的」页、下载中心、本地漫画与缓存管理页均可直达资源包导入/导出，支持将已下载的漫画原图与超分磁盘缓存按漫画/章节流式打包为 `.kirapack` 资源包，提供一键系统分享、Android 免权限 SAF 流式保存到手机任意目录、自定义目录权限探测以及暂存资源包原地单删/全部清理；在另一台设备导入后自动重写路径合并离线书库与超分缓存，自动写入导入保护标记免疫自动淘汰与默认清理，并支持导入前超分缓存上限预警与一键扩容，实现平板算力预超分、手机免算 `0 ms` 直读。
- **独立「阅读设置」与精细化「缓存管理」**：「我的」页面可直达漫画/轻小说统一「阅读设置」与「缓存管理」，提供分类存储占比总览、支持分项勾选的一键清理弹窗（逐项显示体积与后果，默认保护跨设备导入/已下载超分成果与已导出的 `.kirapack` 文件）、有界虚拟化超分缓存树状列表（原地静默刷新不跳顶不折叠、展示导入/已下载保护标记、支持本次会话免确认连续删与批量勾选删除）、容量上限设置（最高 `4 GB` / 不限），以及单字体/单模型删除与 KV 搜索排序。

[![](https://files.seeusercontent.com/2026/11/15/Rb6x/20261115172824814.png)](https://kira.caolib.qzz.io/)



<details>
  <summary>查看更多截图</summary>
<table>
  <tr>
    <td><img src="https://files.seeusercontent.com/2026/10/26/yPa3/1.jpg"/></td>
    <td><img src="https://files.seeusercontent.com/2026/10/26/hMo3/2.jpg"/></td>
  </tr>
  <tr>
    <td><img src="https://files.seeusercontent.com/2026/10/26/j3jM/3.jpg"/></td>
    <td><img src="https://files.seeusercontent.com/2026/10/26/gMh0/4.jpg"/></td>
  </tr>
</table>
</details>

## 开发

[开发指南](docs/development.md)

## 免责声明

> **请在使用本应用前仔细阅读以下声明：**
>
> - 本应用为非官方第三方客户端，仅基于第三方平台提供的接口或公开可访问资源进行内容展示与访问。
> - 本应用不生产、上传、编辑、修改或预先审查具体展示内容，相关内容均来源于第三方返回结果，开发者无法对其进行完全控制。
> - 下载的图片、文字等资源请在下载后 24 小时内自行删除，不得未经授权传播或用于商业用途。
> - 本应用展示的内容中，可能包含成人内容或其他不适宜未成年人浏览的信息；如您未满 18 周岁，或您所在地法律法规禁止访问相关内容，请立即停止使用本应用。
> - 用户应自行判断相关内容是否适合浏览，并确保其使用行为符合所在地法律法规。
> - 如第三方内容存在侵权、违法、违规或其他不当情形，相关责任原则上由内容提供方承担；开发者将在收到有效通知后，根据实际情况采取必要处理措施。
>
> ✅**继续使用本应用，即表示您已阅读、理解并同意上述说明；如您不同意，请立即停止使用并卸载本应用。**
