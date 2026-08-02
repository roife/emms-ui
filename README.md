# emms-ui

`emms-ui` 是建立在 [EMMS](https://www.gnu.org/software/emms/) 之上的音乐资料库界面，目标是在不替换 EMMS 播放器、播放列表和缓存的前提下，提供接近 iTunes 的浏览与 Now Playing 体验。

当前版本包含三个可直接使用的界面：

- 响应式专辑封面网格：按窗口像素宽度实时重排封面数量。
- 可配置歌曲表格：任意选择 EMMS 属性作为列，支持表头和命令排序。
- 单页左右并排的 Now Playing：左栏是逐行切片的大封面、歌曲信息、进度条和播放按钮，右栏可关闭或切换为元信息、同步歌词、播放列表。

## 依赖

- Emacs 29.1 或更新版本。
- EMMS 26 或兼容版本，并已启用 `emms-cache`。
- [LuciusChen/image-slice](https://github.com/LuciusChen/image-slice) 0.1.0 或兼容版本，用于 Now Playing 封面的逐行测量与切片。
- GUI Emacs 才会显示图片；终端 Emacs 仍可使用表格与文字功能。
- 可选的 FFmpeg：当专辑目录没有 `cover` / `front` / `folder` 图片时，异步抽取音频文件中的内嵌封面。

这个包不会建立第二份音乐数据库。专辑、歌曲和元信息都直接来自 `emms-cache-db`，播放仍完全交给 EMMS。

## 安装

项目位于 `~/code/emms-ui`，`image-slice` 依赖位于 `~/code/image-slice`。如果需要重新安装依赖：

```sh
git clone https://github.com/LuciusChen/image-slice.git ~/code/image-slice
```

把两个目录加入 `load-path`：

```elisp
(use-package image-slice
  :load-path "~/code/image-slice"
  :demand t)

(use-package emms-ui
  :load-path "~/code/emms-ui"
  :after (emms image-slice)
  :commands (emms-ui emms-ui-albums emms-ui-tracks
                      emms-ui-now-playing)
  :bind (("C-c m u" . emms-ui)
         ("C-c m U" . emms-ui-now-playing)))
```

或者不用 `use-package`：

```elisp
(add-to-list 'load-path (expand-file-name "~/code/image-slice"))
(add-to-list 'load-path (expand-file-name "~/code/emms-ui"))
(require 'image-slice)
(require 'emms-ui)
```

可选的全局模式会在 `C-c e` 下安装一组入口和播放按键：

```elisp
(emms-ui-mode 1)
```

## 入口

| 命令 | 功能 |
|---|---|
| `M-x emms-ui` | 打开专辑网格 |
| `M-x emms-ui-albums` | 打开专辑网格 |
| `M-x emms-ui-tracks` | 打开完整歌曲表格 |
| `M-x emms-ui-now-playing` | 打开 Now Playing 工作区 |

如果 EMMS 缓存刚建立或音乐文件改变，在 EMMS 中更新缓存后按 `g` 刷新界面。

## 专辑网格

封面尺寸由 `emms-ui-album-cover-size` 控制，默认 190 像素。窗口宽度改变时，界面会在 redisplay 后防抖重排，不需要手动刷新。

| 按键 | 功能 |
|---|---|
| `n` / `p`、左右方向键 | 前后移动 |
| 上下方向键 | 移动一整行 |
| `RET` | 用这张专辑替换当前播放列表并播放 |
| `v` | 在歌曲表格中查看这张专辑 |
| `a` | 将专辑追加到当前播放列表 |
| `/` | 过滤 |
| `C-c C-k` | 清除过滤 |
| `s` / `S` | 选择排序字段／反转方向 |
| `t` | 打开完整歌曲表格 |
| `N` | 打开 Now Playing |
| `g` | 重新读取 EMMS 缓存 |
| `q` | 关闭 buffer |

封面发现直接复用 EMMS Browser：先查 emms-ui 为内嵌封面生成的缓存，再按 `emms-browser-covers` 和 `emms-browser-thumbnail-filter` 查找歌曲目录中的图片。仍然找不到时，只为当前可见的专辑异步运行 FFmpeg，最多同时运行 `emms-ui-cover-extract-concurrency` 个进程。

## 歌曲表格

默认列由 `emms-ui-track-columns` 配置：

```elisp
(setq emms-ui-track-columns
      '(status title duration artist album genre year plays))
```

内置列包括：

```text
status title duration artist album-artist album genre year
track-number disc-number composer plays last-played path
```

也可以直接填写任意 EMMS 属性，未知属性会自动生成列名并以文字方式显示：

```elisp
(setq emms-ui-track-columns
      '(status title artist info-bpm info-comment path))
```

按 `C` 可以只为当前歌曲表格临时选择和排列列。常用操作：

| 按键 | 功能 |
|---|---|
| `RET` | 播放当前行，并把当前过滤结果作为播放顺序 |
| `a` | 将当前歌曲追加到播放列表 |
| `A` | 播放当前歌曲所在专辑 |
| `/` / `C-c C-k` | 设置／清除过滤 |
| `s` / `S` | 选择排序列／反转方向 |
| `C` | 配置当前 buffer 的列 |
| `N` | 打开 Now Playing |
| `g` | 刷新 |
| `q` | 关闭 buffer |

表头也可以用鼠标点击排序。

## 过滤语法

专辑与歌曲界面使用相同语法。所有词是 AND 关系；前缀 `-` 表示排除，包含空格的值用引号包围。

```text
Aimer
artist:Aimer genre:Anime
album:"Brave Shine"
year:2024 -genre:Soundtrack
title:"I Beg You" -album:live
```

支持字段：`title`、`artist`、`albumartist`、`album`、`genre`、`year`、`path` 和 `lyrics`。没有字段的词会搜索标题、艺术家、专辑、类型、年份和路径。

## Now Playing

`M-x emms-ui-now-playing` 会保存当前 window configuration，并在一个 buffer、一个 window 中绘制完整页面，按 `q` 时恢复原布局。左右栏始终并排，不会在窄窗口下把详情栏移到下方；右栏内容较长时会继续向页面下方延伸，不要求和左栏等高。

封面不是一个独立的大图片控件。页面先生成右栏的每一行，再用 [LuciusChen/image-slice](https://github.com/LuciusChen/image-slice) 按这些实际行高把封面切成对应的横条；每条封面和同一行的右栏内容一起插入当前 buffer。改变窗口尺寸时会重新换行、测量和切片。

| 按键 | 功能 |
|---|---|
| `SPC` | 播放／暂停 |
| `<` / `>` | 上一首／下一首 |
| `[` / `]`、左右方向键 | 调用 EMMS 后退／前进 `emms-seek-seconds` 秒 |
| `r` | 随机播放开关 |
| `R` | 循环关闭 → 循环列表 → 单曲循环 |
| `m` | 右栏显示元信息 |
| `l` | 右栏显示完整歌词 |
| `p` | 右栏显示当前播放列表 |
| `0` | 关闭右栏 |
| `q` | 退出并恢复原窗口布局 |

进度条可以用鼠标点击或把 point 移到条上按 `RET` 跳转。同步 LRC 歌词会完整显示，当前行加粗并带 `>`；过去的歌词使用弱化 face。播放列表中按 `RET` 可跳到该歌曲。

## 常用自定义项

```elisp
(setq emms-ui-album-cover-size 220
      emms-ui-now-playing-cover-max-size 640
      emms-ui-now-playing-default-details 'lyrics
      emms-ui-now-playing-details-ratio 0.40
      emms-ui-cover-extract-concurrency 2)
```

所有 face 都在 `emms-ui` custom group 中，并继承 Emacs 标准 face，能随明暗主题切换。

## 开发与验证

```sh
cd ~/code/emms-ui
make test
make compile
```

`Makefile` 默认从 `~/code/image-slice` 加载依赖；其他位置可通过 `IMAGE_SLICE_DIR=/path/to/image-slice` 覆盖。当前测试覆盖字段过滤、否定和引号语法、专辑聚合与曲序、数值排序、LRC offset 和当前行定位、响应式列数，以及任意 EMMS 属性列。`make compile` 将编译警告视为错误。

## License

GPL-3.0-or-later。
