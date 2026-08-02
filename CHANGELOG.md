# Changelog

## 0.1.0 — 2026-08-02

- 添加按窗口像素宽度实时重排的专辑封面网格。
- 添加可配置 EMMS 属性、过滤和排序的歌曲表格。
- 添加单 buffer 左右并排的 Now Playing，并复用 LuciusChen/image-slice 按右栏实际行高拆分左栏封面。
- 添加可切换的元信息、同步歌词和播放列表详情栏。
- 复用 EMMS Browser 查找本地封面，并为 EMMS 尚未提供的内嵌封面提取保留限流 FFmpeg 队列。
- 播放、seek、随机/循环、播放列表 source、时间格式和自然曲序直接复用 EMMS API。
- 添加字段过滤语法、ERT 测试、真实资料库冒烟测试和视觉 QA 夹具。
