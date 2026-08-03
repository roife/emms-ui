# emms-ui

`emms-ui` 是 EMMS 的界面层。它不建立音乐数据库、不解析媒体文件，也不实现播放器；所有音乐功能都直接交给 EMMS，只负责把已有能力组合成接近 iTunes 的三个界面。

## 功能

- 专辑封面网格
  - 直接用 `emms-browser-make-sorted-alist` 聚合专辑。
  - 直接用 `emms-browser-get-cover-from-path` 请求 `large` 封面，再按配置尺寸显示。
  - 根据窗口像素宽度实时重排每行专辑数。
  - 支持正则过滤、按专辑／艺术家／年份排序、反向排序。
  - 点击专辑封面进入完整歌曲表格，并附加精确匹配该专辑的 EMMS filter；清除过滤后恢复全部歌曲。
- 歌曲表格
  - 基于 Emacs 内置 `tabulated-list-mode`。
  - `emms-ui-track-columns` 可配置任意 EMMS track property。
  - `C` 可从当前曲库实际存在的属性中选择列。
  - 点击表头或按 `s` 排序；支持正则过滤。
  - 可播放当前过滤／排序结果、追加歌曲、播放所在专辑。
- Now Playing
  - 一个 buffer 内提供四个互斥的视图，不再分栏。
  - `c` 显示封面、歌名、专辑、艺术家、进度条和播放控制。
  - 封面向 EMMS 请求 `large`，通过 [LuciusChen/image-slice](https://github.com/LuciusChen/image-slice) 按逻辑行切片，并根据窗口宽高实时调整尺寸。
  - `m`、`l`、`p` 分别显示完整元信息、同步歌词和当前播放列表。
  - 当前歌词加粗并带 `>`；歌词解析完全使用 `emms-lyrics-read-file`。
  - 播放、暂停、上一首、下一首、seek、随机和列表循环均直接调用 EMMS。

过滤使用 `emms-filters-make-filter-fields-search`，搜索歌名、艺术家、专辑艺术家、专辑、类型和文件名。输入是 Emacs 正则表达式；本包不再维护额外的字段查询语言。

## 依赖

- Emacs 29.1+
- EMMS 26+
- [LuciusChen/image-slice](https://github.com/LuciusChen/image-slice) 0.1.0+

需要先按 EMMS 自己的方式启用 cache、Browser 和播放器。终端 Emacs 可使用文字界面，图片只在 GUI Emacs 中显示。
`emms-browser-covers` 必须能响应 `large`；EMMS 自带的 `emms-browser-cache-thumbnail` 当前会对该尺寸返回 `nil`，可让用户配置的封面后端提供原图或生成大图。

## 安装

```elisp
(add-to-list 'load-path (expand-file-name "~/code/image-slice"))
(add-to-list 'load-path (expand-file-name "~/code/emms-ui"))
(require 'emms-ui)
```

或使用 `use-package`：

```elisp
(use-package emms-ui
  :load-path "~/code/emms-ui"
  :after emms
  :commands (emms-ui emms-ui-albums emms-ui-tracks
                     emms-ui-now-playing))
```

## 入口与按键

| 命令 | 功能 |
|---|---|
| `M-x emms-ui` / `M-x emms-ui-albums` | 专辑网格 |
| `M-x emms-ui-tracks` | 歌曲表格 |
| `M-x emms-ui-now-playing` | Now Playing |
| `M-x emms-ui-mode` | 启用全局 `C-c e` 前缀键 |

专辑和歌曲界面都使用 `/` 过滤、`C-c C-k` 清除过滤；所有界面都可用 `g` 刷新、`q` 退出。

专辑网格：

| 按键 | 功能 |
|---|---|
| `n` / `p`、方向键 | 移动 |
| 鼠标点击封面 | 进入歌曲表格并按该专辑过滤 |
| `RET` | 播放专辑 |
| `a` | 追加专辑 |
| `v` | 进入歌曲表格并按该专辑过滤 |
| `s` / `S` | 选择排序／反向排序 |
| `t` / `N` | 歌曲表格／Now Playing |

歌曲表格：

| 按键 | 功能 |
|---|---|
| `RET` | 播放当前行，并使用当前表格顺序作为播放列表 |
| `a` / `A` | 追加歌曲／播放所在专辑 |
| `s` | 按当前列排序 |
| `C` | 选择当前 buffer 的列 |
| `N` | Now Playing |

三个入口都使用 `switch-to-buffer`，因此会在当前窗口直接切换，不受 `display-buffer` 分窗规则影响。点击专辑不会建立独立歌曲子集：Tracks 仍以完整 EMMS cache 为数据源，只附加一个限定 `info-album` 的精确 filter；按 `C-c C-k` 即可恢复全部歌曲。

Now Playing：

| 按键 | 功能 |
|---|---|
| `SPC` | 播放／暂停 |
| `<` / `>` | 上一首／下一首 |
| `[` / `]`、左右方向键 | 后退／前进 |
| `r` / `R` | 随机播放／列表循环 |
| `c` / `m` / `l` / `p` | 封面／元信息／歌词／播放列表 |
| `q` | 退出 |

## 配置

```elisp
(setq emms-ui-album-cover-size 220
      emms-ui-track-columns
      '(status info-title info-playing-time info-artist
               info-album info-composer play-count)
      emms-ui-now-playing-cover-max-size 640
      emms-ui-now-playing-default-view 'cover)
```

## 边界

已删除旧实现中的自定义 LRC 解析、LRC offset／增强标签处理、字段查询语言、专辑 struct、图片缓存、FFmpeg 内嵌封面提取队列和自定义三态循环状态机。EMMS 没有提供的音乐能力，本包不补做。

```sh
make compile
make test
```

`make compile` 会把 byte-compile warning 当作错误。生产代码、测试和视觉夹具的全部 `.el` 文件总行数保持在 1000 行以内。

## License

GPL-3.0-or-later。
